---
name: np-service-workflows
description: "Use when writing or modifying nullplatform service workflows and scripts — workflow YAML structure, build_context scripts, do_tofu, entrypoints, write_outputs scripts, and execution conventions."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "save the workflow YAML and scripts into the service directory (local files)"
    - "run them: np-agent, np service-action exec, np service workflow exec, tofu/terraform, cloud CLIs"
    - "CI runs: np CLI install, np service-action exec, np service action update / np link action update --results (the job runs them, not the agent)"
  drop: []
---

# Nullplatform Service Scripts

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Conventions for YAML workflows, build_context/do_tofu scripts, and service entrypoints.

## What this server can do here

The scripts below run on a host with `np-agent`, `np`, `tofu` and a shell. This agent has
none of that: `needs CLI: local files, np-agent, np service workflow exec, tofu`. What it
can do is **write the content** (YAML, `build_context`, `do_tofu`, `write_*_outputs`,
`entrypoint`, handlers, HCL) and return it for the user to save and run, following the
rules and templates here.

To read the platform side before writing:

- Service spec, its attributes and which have `export: true` (decides whether
  `write_service_outputs` is needed): `np_read {entity: "service_specification", id: "<spec_id>"}`.
- The spec's actions (create/update/delete/custom) and link specs:
  `np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "<spec_id>"}}`,
  `np_list {entity: "service_specification/link_specification", params: {id: "<spec_id>"}}`
  (`np_describe {entity}` gives the exact path params).
- An existing service or link, to see real `attributes`: `np_read {entity: "service", id}`,
  `np_read {entity: "link", id}`.
- Payload shape of a call: `np_describe {entity, include_body_schema: true}`.

The `np service patch` / `np link patch` calls inside `write_*_outputs` are part of the
script the user runs locally; the agent does not execute them. Updating a service or link
directly from here is `np_patch {entity: "service" | "link", id, body: {attributes: {…}}}`,
a write that goes through only if this connection's token allows it, and only after confirming with the user.

## Critical Rules

1. **Always `set -euo pipefail`** in all scripts
2. **VALUES is a FILE PATH** — read with `yaml_value()`, never `echo "$VALUES" | jq`
3. **Merge parameters with attributes** — `(.service.attributes // {}) * (.parameters // {})`
4. **Entrypoint MUST bridge** `NP_API_KEY` → `NULLPLATFORM_API_KEY` (agent mode; in CI mode the
   key is already `NULLPLATFORM_API_KEY` from a secret and the bridge is a harmless no-op — keep it)
5. **$SERVICE_PATH must be absolute** — resolve relative paths with fallback to `~/.np/` (agent
   mode; in CI mode it is the checkout, pass it explicitly from the job)
6. **Derive names from `$CONTEXT`** — scope slug, app slug, tags, and role names are in `$LINK`. Do NOT call the API to resolve them. See `docs/build-context-patterns.md`
7. **Truncate ALL resource names** with `sanitize_name()` — IAM User max 64, IAM Policy max 128, S3/RDS max 63, ElastiCache max 40. See Resource Name Limits table in `docs/build-context-patterns.md`

## Workflow YAML Structure

```yaml
steps:
  - name: build context
    type: script
    file: $SERVICE_PATH/scripts/<provider>/build_context
    output:
      - name: OUTPUT_DIR
        type: environment
      - name: TOFU_MODULE_DIR
        type: environment
      - name: TOFU_INIT_VARIABLES
        type: environment
      - name: TOFU_VARIABLES
        type: environment

  - name: tofu
    type: script
    file: $SERVICE_PATH/scripts/<provider>/do_tofu
    configuration:
      TOFU_ACTION: apply  # or "destroy" for delete workflows
```

Optional post-tofu step for services with export fields:
```yaml
  - name: write service outputs
    type: script
    file: $SERVICE_PATH/scripts/<provider>/write_service_outputs
```

## Standard Workflows

| Workflow | Action | TOFU_ACTION | Extra steps |
|----------|--------|-------------|-------------|
| create.yaml | Provision resource | apply | write_service_outputs (if export fields) |
| delete.yaml | Destroy resource | destroy | - |
| update.yaml | Update resource | apply | write_service_outputs (if export fields) |
| link.yaml | Connect app (create) | apply (permissions) | build_permissions_context + write_link_outputs |
| link-update.yaml | Update link | apply (permissions) | build_permissions_context + write_link_outputs |
| unlink.yaml | Disconnect app (delete) | destroy (permissions) | build_permissions_context |

## Environment Variables by Stage

| Variable | Set by | Available in | Content |
|----------|--------|-------------|---------|
| `NP_ACTION_CONTEXT` | Agent (binding env) — CI: the job, from the `workflow_dispatch` input | entrypoint | Notification JSON |
| `NP_API_KEY` | Agent (flag/env) — CI: absent | entrypoint | API key |
| `NULLPLATFORM_API_KEY` | entrypoint (bridge) — CI: the job, from a secret | np CLI, handlers | Same key, np CLI name |
| `ACTION_*` | np service-action exec (both modes) | handlers | `ACTION_TYPE`, `ACTION_SERVICE_ID`, `ACTION_SERVICE_SLUG`, `ACTION_SERVICE_SPECIFICATION_ID`, `ACTION_LINK_ID`, `ACTION_LINK_SLUG`, … |
| `CONTEXT` | np service-action exec | build_context | Notification JSON |
| `VALUES` | np service workflow exec | build_context | **File path** to values.yaml |
| `SERVICE_PATH` | entrypoint | all scripts | Absolute path to service dir |
| `ACTION_SOURCE` | entrypoint | handlers | "service" or "link" |
| `OUTPUT_DIR` | build_context | do_tofu | Temp dir for tofu execution |
| `TOFU_MODULE_DIR` | build_context | do_tofu | Path to deployment/ or permissions/ |
| `TOFU_INIT_VARIABLES` | build_context | do_tofu | Backend config flags |
| `TOFU_VARIABLES` | build_context | do_tofu | `-var=` flags |
| `TOFU_ACTION` | workflow YAML | do_tofu | "apply" or "destroy" |

## Script Conventions

### build_context
- Reads `CONTEXT` (JSON) and `VALUES` (file path)
- Merges `.service.attributes` with `.parameters` (parameters win)
- Reads static config from values.yaml via `yaml_value()`
- Exports: `OUTPUT_DIR`, `TOFU_MODULE_DIR`, `TOFU_INIT_VARIABLES`, `TOFU_VARIABLES`

### do_tofu
- Generic, same for all services
- Copies module to temp dir, runs `tofu init + apply/destroy`

### write_service_outputs / write_link_outputs
- Reads tofu outputs, updates service/link attributes via `np service patch` / `np link patch`
- Only needed if spec has fields with `export: true`

### Entrypoint
- Bridges `NP_API_KEY` → `NULLPLATFORM_API_KEY`
- Resolves `SERVICE_PATH` to absolute (with `~/.np/` fallback)
- Dispatches to `./service` or `./link` handler

## Running in CI (github channel)

The scripts above do not change. What changes is who sets the first three variables and how
results go back. Everything here is for the user's job and workflow to run
(`needs CLI: np CLI, np service-action exec`); the agent writes the content (workflow file,
scripts) and returns it:

- The job exports `NP_ACTION_CONTEXT` from the `workflow_dispatch` input and
  `NULLPLATFORM_API_KEY` from a secret, installs the np CLI, authenticates to the cloud, and
  calls `np service-action exec --live-report --live-output --script <handler>` from the
  checkout. `--live-report` reports progress on the action; `--live-output` streams logs.
- `SERVICE_PATH` is a path inside the checkout. Export it from the job (or let the entrypoint
  derive it from its own location) — the `~/.np/` fallback never applies.
- Results must be written back explicitly or the service stays `pending`:
  `np service action update --results '<json>'` for service actions,
  `np link action update --results '<json>'` for link actions. `write_service_outputs` /
  `write_link_outputs` already do this in agent mode; in a runner that calls `tofu` directly,
  the runner has to. (These are commands inside the scripts the user runs, not agent steps.)
- Two handler styles are valid: this bundle's `entrypoint` → `np service workflow exec`
  (recommended, keeps every convention here), or a runner that resolves the module with
  `np service-action get-exec-path --lookup-by descend-by-action-and-link-slug` and runs
  `tofu` itself. Read the client's workflow before choosing (ask the user for it; the agent
  cannot read the repository); it dictates the repository layout.

The channel, the payload shape and the workflow contract:
`np_skill_read {name: "np-notification-manager", path: "docs/github-channel.md"}`.

For detailed patterns and templates, see:
- `docs/build-context-patterns.md` — yaml_value, merge, provider profiles, permissions context
- `docs/entrypoint-reference.md` — full entrypoint, handler, and output script templates (served from upstream; templates for the user to save)
