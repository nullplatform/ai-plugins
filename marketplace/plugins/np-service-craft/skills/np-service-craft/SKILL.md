---
name: np-service-craft
description: "This skill should be used when the user asks to \"manage services\", \"list services\", \"register a service\", \"test a service\", \"modify a service\", \"resend service notification\", or needs to orchestrate the full nullplatform service lifecycle — creation, registration (package or CI channel), and testing."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - local files of the service repo (scan services/ or <slug>/specs/, read/edit specs, workflows, scripts, terraform, Dockerfile)
    - git clone of a reference service repo or of tofu-modules; git tag of the service repo
    - tofu/terraform init and apply
    - docker build/push of the service image and digest capture (docker, aws ecr, az acr, gcloud)
    - reading the local agent log and the agent's --tags
    - cloud CLI session checks (aws sts, az account)
    - gh (workflow runs, repo visibility, workflow file, OIDC subject claim) for CI mode
    - np-CLI runs with a captured NP_ACTION_CONTEXT (CI mode local test)
    - "read a notification's delivery result on its own (GET /notification/{id}/result; register-service-ci.md): np_read the notification, or the list with include_results, and take results"
  drop:
    - scripts/resend_notification.sh
---

# Nullplatform Service Wizard

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Orchestrator to create, list, register, and test Nullplatform services.

This server has no shell and no access to the user's repo. Everything that touches local
files, git, `tofu` or the agent process is `needs CLI`: keep the guidance, and hand the user
the file contents or the command to run themselves.

## Critical Rules

1. Read the platform with `np_list` / `np_read`; find the exact shape of a call with `np_describe`.
2. **Confirm before any mutating operation**. Explain WHAT and WHY, then ask to proceed. `np_create` / `np_update` / `np_patch` / `np_delete` go through only if this connection's token allows them.
3. Ask the user every user-facing question directly, with concrete options and a recommended default.
4. **Decide the execution mode first** (`docs/execution-modes.md`). The channel decides who runs
   an action, and nothing below `np service-action exec` changes between modes:
   - **Agent mode** — services ship as an OCI image, packaged. `service_definition` publishes a
     package revision pinning the specs and the image; the agent association emits a
     package-exec channel with `worker_orchestrator = true`. Packaging is a **mode of those
     modules**, not a replacement — both layers still apply, in order. The legacy git-clone
     flow still works for services that have not moved.
   - **CI mode** — a `github` (or `gitlab`) channel dispatches the action to a workflow in a
     repository the client owns; the runner checks the code out and runs it. No image, no
     package, no agent. Registration is spec + channel (`docs/register-service-ci.md`).
   A service with no `package` block is **not** legacy until you have checked which channel
   filters on its spec. Never run both modes against the same spec.
5. **The package model itself lives in `np-package-builder`** — worker-bridge image contract,
   agent/worker architecture, `allowedRegistries`, artifact forms, the `np package` CLI, the SDK,
   legacy migration. Reference it; never restate it here.
6. **Reference specialized skills** for detailed conventions (read with `np_skill_read {name}`):
   - `np-package-builder` — the package model, worker-bridge image, agent workers
   - `np-service-specs` — spec file authoring (service-spec.json.tpl, link specs, values.yaml)
   - `np-service-workflows` — workflow YAML structure, build_context, entrypoints
   - `np-service-creator` — terraform registration patterns
   - `np-agent-local-setup` — local agent setup for testing
   - `np-notification-manager` — channel operations; owns the `github` channel flow
     (`np_skill_read {name: "np-notification-manager", path: "docs/github-channel.md"}`) that CI mode relies on

Infrastructure-as-code rule: `np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}`.

## Reference Documentation

Read with `np_skill_read {name: "np-service-craft", path: "docs/<file>"}`:

- `docs/service-structure.md` — the directory layout of a service (image is the unit of delivery)
- `docs/execution-modes.md` — agent vs CI, how to decide and detect
- `docs/create-service.md`
- `docs/register-service.md` — agent mode (package)
- `docs/register-service-ci.md` — CI mode (spec + github channel)
- `docs/test-environment.md`
- `docs/execution-flow.md` — notification → (agent worker | GitHub workflow) → workflow chain
- `docs/troubleshooting.md`

Registering a service as a package (agent mode) is service-specific; the model behind it is
`np-package-builder`:
`np_skill_read {name: "np-service-creator", path: "docs/packaged-service.md"}`.

Load only when needed: `docs/link-provisioning.md` (creating links, permissions, credentials).

## Available Commands

| Command | Description |
|---------|-------------|
| `/np-service-craft` | List services and their registration status |
| `/np-service-craft create` | Create service (from template or guided new) |
| `/np-service-craft modify <name>` | Modify existing service |
| `/np-service-craft register <name>` | Register the service: package + agent channel, or spec + github channel |
| `/np-service-craft test <name>` | Local testing: with the agent, or with a captured context (CI mode) |
| `/np-service-craft resend-notification <id> [channel_id]` | Resend notification for retesting |
| `/np-service-craft examples` | Show available example templates |

## Command: List Services (no args)

1. `needs CLI: local files` — scan `services/` (or `<slug>/specs/` at the repo root) for `specs/service-spec.json.tpl`, read each spec, find its `service_definition` module in `nullplatform/main.tf` and whether it carries a `package` block, check its association in `nullplatform-bindings/main.tf` for `worker_orchestrator = true`, and whether its slug appears in the agent's `worker_orchestrated_packages`. Without a shell, ask the user to paste the specs and the `main.tf` files.
2. What the platform knows: `np_list {entity: "service_specification", filters: {nrn: "<nrn>"}}`. From the result, take slug, name and id of each. A spec listed here is registered. Packages: `np_list {entity: "packages", filters: {nrn: "<nrn>"}}`.
3. For a service with **no** `package` block or **no** association, resolve its mode from the API before labelling it (`docs/execution-modes.md`, "Detecting the mode"): a `github` channel filtering on its slug or id means **CI mode**, an `exec` agent channel means legacy, no channel means not registered.
4. Show table: Service | Slug | Category | Mode | Package version / `owner/repo@ref · workflow` | Worker wired.
5. Mark **legacy** only a service whose channel is an `exec` agent channel.

## Command: create

See `docs/create-service.md`. Ask the **execution mode** first (`docs/execution-modes.md`),
then two paths:
- **Path A**: From reference example (pick it from the Samples table of the public docs, clone only that repo at its tag, copy, adapt)
- **Path B**: New service (guided discovery, delegates to `np-service-specs` and `np-service-workflows` for conventions)

## Command: modify <name>

1. `needs CLI: local files` — verify `services/<name>/` exists (ask the user to paste what is there).
2. List files with their roles (`docs/service-structure.md`).
3. Ask what to modify (spec, link, deployment, workflows, entrypoints, values).
4. Assist with the modification; return the changed file contents for the user to save.

## Command: register <name>

Resolve the mode first (`docs/execution-modes.md`: ask, or detect it from the NRN's channels).

- **Agent mode** — `docs/register-service.md`. Tags, builds and pushes the image (`needs CLI: docker`), adds the `package` block to `service_definition`, sets `worker_orchestrator` on the association, and wires the worker. The agent returns the terraform for the user to save and apply.
- **CI mode** — `docs/register-service-ci.md`. Creates the spec, creates a `github` channel filtered by the spec **slug** (delegating to `np-notification-manager` for the channel questions and validations), and checks the client's workflow handles the slug.

## Command: test <name>

See `docs/test-environment.md`. Agent mode: prerequisite `np-agent-local-setup` (`needs CLI`: the agent runs on the user's machine). CI mode: no agent — the user runs the handler with a captured `NP_ACTION_CONTEXT` (`needs CLI: np`), then a real dispatch is verified (the run itself is `needs CLI: gh`; the dispatch result is readable here).

## Command: resend-notification <id> [channel_id]

Writes need this connection's token to allow them; confirm with the user first.

- All channels: `np_create {entity: "notification/resend", id: "<notification_id>", body: {}}`
- One channel: `np_create {entity: "notification/resend", id: "<notification_id>", body: {channel_ids: [<channel_id>]}}` (numeric id)

Find notification IDs: `np_list {entity: "notification", filters: {nrn: "<nrn>", source: "service"}}`.
Check the result: `np_list {entity: "notification", filters: {nrn: "<nrn>", source: "service", include_results: true}}`, or `np_read {entity: "notification", id: "<id>"}` and read `results` if present.

## Command: examples

List the sample services from the **Samples** table of the public docs' Sample services page (one row per service, with its `repo/path`), read as explained in the catalog
(`np_skill_read {name: "np-rules", path: "references/scopes-services-catalog.md"}`), then summarize the specs of
the one the user picks. `needs CLI: git clone` of its repo at its resolved ref to read the specs; without it, ask the user to paste them.
Never clone `nullplatform/services` for this — it is a legacy index.
