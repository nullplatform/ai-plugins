---
name: np-package-builder
description: "Use when the user works with nullplatform PACKAGES or the control-plane runtime around them — creating a package (of kind scope, service or simple), scaffolding a plugin, running a local agent, publishing a package, registering an artifact with a changelog, how the agent runs workers, worker bridge image, migrating a scope to packages, pinning a worker image, allowedRegistries, publishing a package with terraform/tofu modules, artifact lookup by tag. Covers the package workflow, the agent+workers architecture and its validations, the plugin SDK, the worker-bridge image contract, old-model migration, and the tofu modules. Over MCP the artifact/package registry can be read and artifacts registered; scaffolding, building, running and `package publish` need the np CLI."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "np package init/dev/test/build/run (scaffold from a git template, mise/bun task runner, docker, local agent)"
    - "np package publish (reads the manifest from the template's describe task, builds/pushes the image, registers spec + actions + scope type + channel + package in one call)"
    - "np artifact login and docker login/push to a registry"
    - "docker pull/run to inspect a published image"
    - "kubectl against the cluster (worker Deployments, agent logs), helm, k3d"
    - "terraform/tofu apply of the tofu modules"
  drop: []
---

# Nullplatform Package Builder

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Build a nullplatform **package**: scaffold from a template, develop locally, run it as a
real agent, and publish it to the platform.

A package = a plugin the platform runs to do work (deploy a scope, provide a service
dependency, or handle a command). A **UI plugin** (dashboard widgets, kind `ui`, template
`ui-bun`) is a package too, with no worker: use `np-ui-plugin-builder` for it. The `np` CLI stays thin — it knows git (templates), the
task runner (mise/bun), docker (local agent), and the platform API. Everything
format-specific lives in the template and is invoked via tasks.

**What this server can and cannot do.** You have no shell, so you cannot run `np package …`,
docker, bun or git. You can read the platform side (artifacts, packages, revisions,
channels, specs) and, when the token allows it, register artifacts and packages. For anything
else, explain the steps and hand the user the commands/files to run: say `needs CLI: <what>`.

## How to work (the method this skill assumes)

1. **Verify in the source of truth, never from memory.** Runtime behavior → read
   `controlplane-agent`; chart values → `helm-charts/charts/agent`; API contracts → the
   service's schema files (`np_describe` for the public API). Quote what the code does, not
   what it should do.
2. **CI green is not "published".** After any publish, confirm the artifact on the platform:
   `np_list {entity: "artifacts", filters: {visible_to: "<nrn>", type: "oci_image"}}`, and
   `np_list {entity: "artifacts/revisions", params: {id: "<artifact id>"}}` for its digests.
   Pulling the image by digest and inspecting `/app/pkg` + `NP_*` envs needs CLI: docker —
   give the user the command.
3. **Read the actual error class.** `repository does not exist` = wrong name or missing ECR
   repo; `403 Forbidden` on push = repo exists, role permissions missing; OIDC `Not
   authorized … AssumeRoleWithWebIdentity` = trust-policy subject mismatch (branch vs tag vs
   immutable `repo:org@ID/...` subjects). Job conclusions lie by omission — read the failing
   step's log.
4. **Prefer idempotent recovery** (existing_tag dispatches, digest-guarded release upserts,
   artifact upserts) over deleting/re-pushing tags. Never rewrite a published tag.
5. **Live-test with real credentials when the user provides them**, with throwaway entities
   you create and delete; assert against direct API reads (`np_read` / `np_list`), not tool
   output.
6. **Annotations are last-write-wins whole-blob** — send the complete set every time.
   Artifact annotations are free-form; action-spec annotations are a closed vocabulary
   (`runs_over`, `show_on`) and other keys are silently stripped.

## Reference documentation (load per task)

Read with `np_skill_read {name: "np-package-builder", path: "<path>"}`.

| Task | Read |
|---|---|
| How the agent runs workers, routing, validations, chart config, hazards | `docs/architecture.md` |
| Reading/writing SDK packages, ctx surface, orchestrator boundary | `docs/sdk.md` |
| worker-bridge image contract, entrypoint dispatch, publish chain | `docs/worker-bridge.md` |
| Migrating an old git-cloned scope/service to packages | `docs/migration.md` |
| Registering packages with terraform/tofu, artifact lookup by tag/digest | `docs/tofu-modules.md` |

## When to Use

- Creating a new scope / service / simple package (the user runs the CLI; you guide)
- Running or testing a package locally (as a real agent, no cluster)
- Publishing / versioning a package on the platform
- Registering artifacts with release metadata (tag, changelog, annotations)
- Iterating: change code → redeploy → bump

## Prerequisites (for the user's machine)

- `np` CLI **2.10.0+**. The `np artifact` suite ships in 2.10.0; the `np package` suite
  registers **hidden** from `np --help` while it stabilizes — the commands work by exact name.
- `docker`, `bun`, `git`, `jq`. `k3d` + `kubectl` + `helm` only for the cluster path.
- An API key (`NP_API_KEY` / `NULLPLATFORM_API_KEY`) and the target app's NRN:
  `organization=..:account=..:namespace=..:application=..`
- SDK: `@nullplatform/plugin@0.0.5` (npm tag `latest`)

To check this server's own session, `np_auth_status {}`.

## It's two commands

```
np package init      # make the code  (pick a template → name)
np package publish   # ship it        (register on the platform)
```

Everything else (`dev` / `test` / `build` / `run`) is optional inner-loop tooling. All of it
is `needs CLI`.

## Package types

`np package init` scaffolds from the **templates registry** — pick a template id that
combines a type (WHAT you're building) with an SDK (HOW it's built):

| Type | Template id | What it is |
|------|-------------|------------|
| **scope** | `scope-bun` | Deployment target — deploy apps to new infra (Kubernetes, Lambda, ECS, bare metal…) |
| **service** | `service-bun` | Application dependency — databases, caches, queues, load balancers, CDNs, observability |
| **simple** | `simple-bun` | Custom command handler — run code when the platform dispatches a command |

## Workflow

Steps 1–3 and 4 are the user's to run (`needs CLI: np, docker, bun`); give them the command
and explain what it does.

### 1. Scaffold

Interactive wizard: `np package init` (pick template → name). Scripted / CI:
`np package init --name "My Scope" --template scope-bun` (`--template` takes an id, an
`owner/repo`, or a git URL; `--ref` pins a branch/tag/commit). `--type` / `--sdk` still work
but are deprecated in favor of `--template`.

### 2. Develop & test

In the package directory: `np package dev` (browser dev UI at http://localhost:3847 + hot
reload) and `np package test`.

### 3. Run it as a real local agent (docker, no cluster)

With the API key exported, `np package run` builds the worker image and runs it as an agent
(runtime=host). It registers with the platform tagged `package:<slug>` and `local:<user>`,
then execs the package per action. Creating a scope of that type in the UI routes it to the
local agent → the action runs → the scope goes `active`. Ctrl+C to stop.

### 4. Publish

`np package publish --nrn "<nrn>" --image registry/repo@sha256:...`
(`--dry-run` previews what gets registered). `needs CLI: np package publish` — it takes the
manifest from the template's local `describe` task and builds the image, which this server
cannot do.

One call registers: the service spec, an action spec per action, the scope type, the agent
notification channel (command type `package-exec`, sources `service` + `telemetry` — the
package's agent also serves `log:read` / `instance:data`), and the **Package + revision +
artifact**. It bumps the patch version by default (`--bump minor|major` or `--version X.Y.Z`
to override) and makes the new revision the package default.

The push registry resolves in order: `--registry <registry>/<repo>` flag → `$NP_PUSH_REGISTRY`
→ git-remote inference (`github.com → ghcr.io/...`, `gitlab.com → registry.gitlab.com/...`,
confirmed in a TTY) → hard error.

What you can do here after the user has published:
- Preview/inspect: `np_list {entity: "packages", filters: {nrn: "<nrn>"}}` (or
  `visible_to`), `np_read {entity: "packages", id}`, revisions with
  `np_list {entity: "packages/revisions", params: {id}}` and
  `np_read {entity: "packages/revisions", params: {id, revisionId}}`, and the difference
  between two revisions with `np_list {entity: "packages/diff", params: {id}, filters: …}`
  (`np_describe {entity: "packages/diff"}` for the revision params).
- The channel: `np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}`; check its
  package name is unique and matches the image.
- The specs: `np_list {entity: "service_specification"}`,
  `np_list {entity: "action_specification"}`.

## Artifact release metadata (CLI 2.10.0)

Artifact revisions carry release metadata alongside the digest. When a CI (or you) registers
an image directly, the CLI form is `np artifact create --nrn … --type oci_image --registry
… --repository … --digest … --tag … --changelog-file … --annotation k=v` (needs CLI). Here
the same registration is:

```
np_create {entity: "artifacts", body: {…}}
```

Writes go through only if this connection's token allows them; confirm with the user first. The
body carries the NRN, type `oci_image`, the registry (host only) / repository / digest, the
tag, the changelog markdown, the annotations and `visible_to`. Take the exact field names
from `np_describe {entity: "artifacts", include_body_schema: true}`; don't guess them.

- `tag`: the human-readable OCI tag; identity stays registry+repository+digest.
- `changelog`: markdown, rendered as **release notes** in the spec's *Versions* tab in the
  console.
- annotations: free-form OCI-style (`org.opencontainers.image.source`,
  `org.opencontainers.image.revision`, …).
- Annotations are non-identity and replace **as a whole** on re-registration (last write
  wins) — always send the complete set.

Registry login in CI without CI-stored credentials (`np artifact login --registry "$HOST"
--application-id "$APP_ID"`) resolves credentials from the application's
`BUILD_DOCKER_REGISTRY_*` parameters (any registry) or `BUILD_AWS_*` keys (exchanged for a
short-lived ECR token), then runs the docker login. `needs CLI: np artifact login, docker`.
To see which parameters the application has: `np_list {entity: "parameter", filters: {nrn: "<app nrn>"}}`
(values of secrets are not shown).

## Custom actions

Templates ship the standard scope actions (`create-scope`, `delete-scope`, blue-green,
`rollback-deployment`, `delete-deployment`, `diagnose-*`) plus a custom example. Add your own
(files the user saves; you can write their content):

1. `src/actions/<name>.ts` — a plain `async (notification, emit) => result`
2. wire it in `src/index.ts` → `actions: { "<name>": { name, type, input, handler } }`
3. `np package publish` — registers it as an action_specification (needs CLI)

## Agent routing (optional)

A scope declares how the platform routes actions to it, in `defineScope`:

```ts
agent: {
  selector: { package: "my-scope" },               // default: { package: <name> }
  entrypoint: "/app/packages/my-scope/entrypoint",  // default from the name
}
```

Omit it for the defaults. `publish` reads this from the manifest to build the channel.

## Iterate

Edit `src/actions/*.ts`, then the user runs `np package run --build` (rebuild image + rerun
agent) and `np package publish --nrn "<nrn>" --image ...` (patch bump + move default). Both
need CLI.

## Two ways to run

| | `np package run` (local) | k3d + `np-controller` (cluster) |
|---|---|---|
| Setup | docker only | k3d + kubectl + helm + operator |
| Speed | seconds | minutes |
| Use for | inner-loop dev | "like production" checks |

## Notes

- **Format-agnostic publish**: the manifest comes from the template's own `describe` task,
  so non-bun templates work too — they just print the manifest JSON.
- **API key**: goes in `NP_API_KEY` or `NULLPLATFORM_API_KEY`. It's embedded in the
  notification channel and used to auth.
- Full CLI reference: `docs/packages.md` in the `nullplatform/cli` repo; for docs here,
  `np_docs_search {query: "packages", section: "cli"}`.
