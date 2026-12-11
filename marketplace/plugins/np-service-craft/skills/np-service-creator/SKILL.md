---
name: np-service-creator
description: "This skill should be used when the user asks to \"register a service in terraform\", \"publish a service package\", \"wire a service worker\", \"create service_definition module\", \"create agent binding\", \"register a service run by GitHub Actions in terraform\", \"notification channel github in terraform\", or needs to work with terraform modules and resources for nullplatform service registration."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "git clone of github.com/nullplatform/tofu-modules at a pinned ref to read the modules' variables.tf, main.tf, locals.tf, data.tf"
    - "git ls-remote / curl against the reference service repos to resolve the latest release and check its Dockerfile"
    - "tofu init / tofu apply (the agent can write the .tf and tfvars content; the user runs them)"
    - "docker buildx imagetools inspect to read the pushed image digest"
    - "jq, grep and ls checks on local specs/ and script files; gh api / gh secret list for the GitHub workflow and secret checks"
  drop: []
---

# Nullplatform Service Creator — Terraform Registration

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Terraform patterns for registering services and publishing them as packages run by workers. This server has no shell: the agent writes the terraform and tfvars as text for the user to save and run, and uses the API tools to inspect what is already registered.

## Critical Rules

1. **Confirm before `tofu apply`**: explain what will be created and why. The agent cannot run it (`needs CLI: tofu`); the user does.
2. **NEVER hardcode module variables from memory**: read them from the module source at the ref you are pinning. The `package` variable's own description is the contract.
3. **Packaging is a mode of `service_definition`, not a different module.** Set its `package` block and set `worker_orchestrator = true` on the agent association. Both layers still apply, in order. → `np_skill_read {name: "np-package-builder"}` for the model behind it.
4. **State `type = "oci_image"` on the artifact.** It defaults to `git_repository`, and an `oci_image` that omits `repository` falls back to `nullplatform/scopes/containers`: it packages the platform's image instead of yours, without failing.
5. **Add your registry to `worker.allowedRegistries`.** It defaults to `["public.ecr.aws/nullplatform/*"]`, so a custom image is silently never pulled.
6. **`repository_*` fields are still required when packaged**: the module reads the spec files over HTTPS on every apply. `repository_branch` must be a tag; the module rejects `main`.
7. **CI mode is `service_definition` without `package` plus a raw `nullplatform_notification_channel`.** No agent association, no image, and (verified on every v7/v8/v9 tag) no module in `tofu-modules` wraps a `github` channel: declare the provider resource directly, filtered by the spec **slug** so spec and channel apply together. Pattern in `docs/terraform-patterns.md`. Rules 3-5 do not apply in this mode; rule 6 still does. The decision between modes belongs to `np-service-craft` (`np_skill_read {name: "np-service-craft", path: "docs/execution-modes.md"}`).

Also read the IaC rule: `np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}`.

## The model, and who owns it

A service ships as an **OCI image** built on the worker-bridge base; `service_definition` publishes a **package revision** whose BOM pins the specs and that image; the agent association emits a **package-exec channel** so the agent spawns a **worker** from it.

**The package model itself belongs to `np-package-builder`** (`np_skill_read {name: "np-package-builder"}`): the worker-bridge image contract and its `NP_*` variables, how the agent runs and routes to workers, `allowedRegistries` and chart config, the artifact reference forms, the `np package init/build/run/publish` CLI, the plugin SDK, and migrating a legacy git-cloned scope or service. Read it there; do not restate it here.

This skill covers what is specific to registering a **service**: its two terraform layers, the spec/link/action wiring, and the gotchas of that path. Read `np_skill_read {name: "np-service-creator", path: "docs/packaged-service.md"}`.

## Module Source of Truth

| Module | Path | Purpose |
|--------|------|---------|
| `service_definition` | `nullplatform/service_definition/` | Specs + (with `package`) the package revision |
| `service_definition_agent_association` | `nullplatform/service_definition_agent_association/` | The channel: package-exec with `worker_orchestrator`, git-clone exec without |
| `agent` | `nullplatform/agent/` | Runs the workers |
| `packaged_service` | `nullplatform/packaged_service/` | Packages spec resources you declare by hand. Creates no channel: not the path for a crafted service |
| `nullplatform_notification_channel` (provider resource) | `terraform-provider-nullplatform`, `docs/resources/notification_channel.md` | CI mode: the `github` channel. No module exists for it |

`scope_definition` packages a scope type the same way; that, and the CLI alternative (`np package publish`, interchangeable with a terraform apply), are covered in `np-package-builder`.

The **v7 line** implements packages and workers: any `v7.x.x` has the model.

Reading the module source: `needs CLI: git` (`git clone --depth 1 --branch <ref> https://github.com/nullplatform/tofu-modules`); no tool here reads GitHub. Ask the user to paste the `variables.tf` / `main.tf` / `locals.tf` of each module at the ref, or to clone and paste them.

Do not copy variables from this skill: infer them from the source each time. If the user cannot provide the source, say the variables are unverified.

## Reference implementations

The GitHub organization is always **`nullplatform`**.

| Service | Repo | Cloud |
|---|---|---|
| AWS S3 Bucket | `nullplatform/services-s-3` | AWS |
| Azure Blob Storage | `nullplatform/services-blob-storage` | Azure |
| PostgreSQL on K8s | `nullplatform/services-postgresql-k-8-s` | cloud-neutral: runs on the cluster |

These are curated layout references, not the list of services that exist: that is the docs inventory, read as explained in `np_skill_read {name: "np-rules", path: "references/scopes-services-catalog.md"}`. All three share the layout and Dockerfile shape in `docs/packaged-service.md` and differ only in slug and in which tools the image installs. PostgreSQL on K8s is the most useful reference when the service is not tied to one cloud.

### Resolving the ref: latest release, then verify

**Do not hardcode a ref.** The latest release must be resolved at the moment it is used. `needs CLI: git, curl`: no tool here lists tags or reads raw GitHub files. Ask the user to run:

```bash
REPO=services-s-3
REF=$(git ls-remote --tags https://github.com/nullplatform/$REPO \
      | awk '{print $2}' | sed 's|refs/tags/||' | grep -v '\^{}' | sort -V | tail -1)
```

Then **verify that ref actually carries the packaged structure** before copying from it (a release can predate the package model, and a tag can point at a scaffold):

```bash
curl -sf "https://raw.githubusercontent.com/nullplatform/$REPO/$REF/Dockerfile" \
  | grep -q "worker-bridge" && echo "packaged" || echo "NOT packaged — try the default branch"
```

If the latest release is not packaged, fall back to the default branch and tell the user which ref you ended up using.

These repos release often, so treat any version named here as a floor, not as current: `services-s-3` is packaged from `v0.3.0` on, `services-postgresql-k-8-s` from `v1.0.2`, and `services-blob-storage` from `v0.1.0` (its earlier `0.0.1` tag still points at a pre-service scaffold). Resolve the actual ref with the commands above rather than reusing one of these.

## Migrating a legacy service

Moving a git-cloned service to packages (image, artifact, `package` block, `worker_orchestrator`, dropping `agent_repo`) is documented end to end in `np-package-builder`. Follow it there, then use the checklist below for the service-specific parts.

## Pre-Registration Checklist

Rows 4-9 are agent mode. In CI mode replace them with the second table. The file, image and GitHub checks are local (`needs CLI: jq, grep, ls, docker, gh`): the agent can run the file checks itself on content the user pastes, and otherwise gives the user the command.

| # | Check | How |
|---|-------|-----|
| 1 | Schema in `attributes.schema` | `<slug>/specs/service-spec.json.tpl` has `.attributes.schema.type` (pasted file, or `jq -e '.attributes.schema.type' <slug>/specs/service-spec.json.tpl`) |
| 2 | No `specification_schema` | `.specification_schema` must be absent from the same file (`jq -e` on it must fail) |
| 3 | Links use `attributes.schema` | each `<slug>/specs/links/*.json.tpl` has `.attributes.schema` |
| 4 | Artifact states `type = "oci_image"` plus registry and repository | read the `package` block |
| 5 | `repository_branch` is a tag, not a branch | read the module block |
| 6 | Image digest matches what was pushed | `needs CLI: docker buildx imagetools inspect <ref>` |
| 7 | Baked entrypoint matches the association's `entrypoint` | compare Dockerfile `ENV` with the module default |
| 8 | Registry is in `worker.allowedRegistries` | read the agent layer |
| 9 | Fields with `export: true` have write_outputs | verify scripts exist in the image (the user pastes them) |

### CI mode (github channel)

| # | Check | How |
|---|-------|-----|
| 4 | Channel filter is by **slug** and not empty | read the `filters` argument |
| 5 | Workflow file exists at `reference` | `needs CLI: gh api "repos/<owner>/<repo>/contents/.github/workflows/<workflow_id>?ref=<reference>"`; ask the user |
| 6 | Workflow declares `workflow_dispatch` with one string input | `needs CLI: grep -E 'workflow_dispatch\|inputs:\|type: *string'` on that file, or check the pasted file |
| 7 | API key secret exists in the repo or Environment the job uses | `needs CLI: gh secret list -R <owner>/<repo>` (Environment secrets: `-e <env>`) |
| 8 | `installation_id` belongs to the owner the repo lives in | compare with the `github-configuration` provider (`np_list {entity: "provider", filters: {nrn: "<nrn>"}}`) and existing github channels (`np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}`) |
| 9 | Only one active channel matches the spec | `np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}`; from the result, keep the `active` ones whose filters name the slug |

The channel body, its validations and the workflow contract are owned by `np-notification-manager` (`np_skill_read {name: "np-notification-manager", path: "docs/github-channel.md"}`); this skill only places them in Terraform.

Use `np_describe {entity: "service_specification", include_body_schema: true}` to check a spec's shape, and `np_describe {entity: "link_specification", include_body_schema: true}` for links, before generating the JSON templates.
