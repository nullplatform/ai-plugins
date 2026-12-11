---
name: np-workflow
description: Build, publish, run, and debug workflows on the Nullplatform workflow engine. Use when the user asks to "create a workflow", "publish a workflow", "list workflow plugins", "trigger a webhook", "check an execution", "manage workflow secrets", "scaffold a workflow YAML", or any workflow-engine task.
mcp:
  status: partial
  ported_from: 49672a6
  needs_cli:
    - "local kit `npx @nullplatform/workflow-kit` (validate, vitest E2E, normalize, publish, run): node/npx"
    - "cloning github.com/nullplatform/workflows (the example corpus): git"
    - "firing a webhook URL (POST to the token-bearing public URL): curl / any HTTP client outside the NP API"
    - "self-hosted engines (NP_WORKFLOW_URL / NP_WORKFLOW_BASE_PATH override): this server only reaches the engine mounted on the NP API"
    - "writing the scaffolded or edited YAML to a local file: local files"
  drop:
    - scripts/config.sh
    - scripts/config_error_body_test.sh
    - scripts/execution.sh
    - scripts/ping.sh
    - scripts/plugins.sh
    - scripts/publish.sh
    - scripts/run.sh
    - scripts/scaffold.sh
    - scripts/trigger.sh
    - scripts/workflow-api.sh
    - scripts/workflows.sh
    - scripts/workflows_parsing_test.sh
---

# np-workflow

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill to interact with the Nullplatform workflow engine through the `np_*` tools. The engine is mounted on the NP API; the server resolves URL and auth. Entities are named `workflows/...` (see `np_describe {entity: "workflows/definitions"}`).

Writes (`np_create`, `np_update`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user before each one.

## Critical Rules

1. **Everything goes through the `np_*` tools.** There is no raw HTTP. The engine URL is the NP API; a self-hosted engine is out of reach (`needs CLI`). Never guess a URL.
2. **Publishing is three idempotent calls** (create/update workflow → set alias → activate). Do not skip activate unless the user asks for it.
3. **Webhook URLs are token-bearing and alias-scoped** — the trailing segment is an opaque capability token minted at activation; a registration without a token has NO reachable URL (re-activate the alias to mint one). Always read URLs from `np_list {entity: "workflows/triggers", filters: {workflowId}}` (or the alias's `triggerStates`). Never invent webhook paths.
4. **Put node fields in `config:`, run params on the trigger.** See "Authoring: config vs inputs" — getting this wrong silently produces a node with empty fields in the canvas and a workflow whose RUN dialog asks for nothing.
5. **Retried starts need an `idempotencyKey`.** The execute body accepts `"idempotencyKey": "<unique-per-logical-event>"` — the engine guarantees ONE execution per `(workflow, key)` (holds across API replicas). First call → 202 + new execution; any repeat → 200 + the SAME execution with `"deduplicated": true`. Use it whenever the caller may retry (queues, webhook redeliveries, cron overlap). The Slack trigger applies this automatically (`slack:<team_id>:<event_id>`); custom trigger plugins pass `ITriggerHandlerContext.idempotencyKey`. The key is visible on the execution record.
6. **New non-trivial workflow → START FROM THE CORPUS, not from scratch.** `github.com/nullplatform/workflows` holds production-grade suites (cost, deploy, governance, runtime-lifecycle, ami-drift) WITH their E2E tests and system docs; they encode the house patterns (streaming pagination, metadata spine, item idempotency, deciders/joins, error routing). `needs CLI: git` to clone it — ask the user to paste the nearest suite's YAML, then adapt it. Use the scaffold templates only for trivial one-or-two-step workflows.
7. **Validate before publishing.** The local kit (below) is the full check but `needs CLI: node`. Server-side, `np_create {entity: "workflows/definitions/validate", params: {id}, body: <definition>}` is a dry run (always 200; read `valid` and `errors`). Its path takes a workflow ref, so it validates against an existing workflow; for a brand-new one there is none yet. Create it (no alias, no activation, so nothing runs) and fix from the create response.

## Local kit: `npx @nullplatform/workflow-kit`

`needs CLI: node 20+`. The public npm package runs the SAME engine + validation + test harness the platform uses, locally. The agent cannot run it; tell the user to:

- `npx np-workflow validate my-workflow.yaml` — parse/normalize/schema + DUAL graph pass ("runtime-parity" findings = would pass submit, fail hosted)
- `npx np-workflow publish my-workflow.yaml --alias live` — validate → new revision → alias repoint+activate (same as the publish flow below)
- `npx np-workflow run <id> --inputs '{"k":"v"}'` — execute on the platform + poll to terminal
- `npx np-workflow normalize my-workflow.yaml` — canonical IWorkflowDefinition JSON

Auth: `NP_API_KEY` or `NP_TOKEN`. E2E tests (vitest) import the harness: `import { runWorkflowE2E } from '@nullplatform/workflow-kit/test';`. The full loop (author → validate → test → publish) is in the corpus's `AUTHORING.md`.

## Authoring: config vs inputs (READ before writing a step)

The engine and canvas distinguish three places a value can live. Putting a value in the wrong one is the #1 authoring bug (empty canvas fields, RUN prompts for nothing, code-exec/log/agent steps that fail because they read from `config`).

- **A node's own `configSchema` fields → `config:`.** `sql` (np-lake-query), `code` (code-exec), `url`/`method`/`headers` (http-request), `model` + `systemPrompt` + `userPrompt` + `outputSchema` (claude-code-agent), `level`/`message` (log), etc. The canvas renders these in their proper field, and `code-exec` / `log` / `claude-code-agent` read **only** from `config` (not from the input merge). `config` resolves `${{ ... }}` expressions, including cross-step `${{ steps.X.outputs.* }}`, `${{ workflow.inputs.* }}`, `${{ secrets.* }}`. Read the plugin descriptor (`np_read {entity: "workflows/plugins", params: {name: "<type>"}}`) to see which fields are config (and which are `x-advanced`, i.e. collapsed).
- **Data a `code-exec` sandbox reads via `$item` → `inputs:`.** The sandbox's `inputs`/`$item` binding is the step's `inputs` only. So pass `row`, `payload`, etc. under `inputs:` and read them as `$item.row`. (`code` stays in `config`.)
- **Run-time parameters → declared on the trigger, not as `variables`.** To make the **RUN dialog prompt** for values, declare them on the **manual trigger's `config.inputs`** (`{ <name>: { type, required, description, default, placeholder } }`) and reference them in steps as `${{ workflow.inputs.<name> }}`. `variables:` is internal mutable state with an `initialValue` — it does NOT prompt at run. A workflow whose params are `variables` will show an empty RUN dialog.

## Secrets & variables (config entries)

Credentials and shared constants NEVER go in YAML. Reference **config entries** instead and manage them with the `config` operations below:

- `${{ secrets.NAME }}` — always redacted in logs/steps/history; the value is **write-only** (no API returns it; rotate by re-setting).
- `${{ vars.NAME }}` — plain shared value, readable.

Entries live at ONE scope — a folder path (`/`, `/jira`) or a `wf_…` workflow id — and resolve with precedence `workflow → deepest folder → ancestors → /` (same name at two scopes = shadowing, most specific wins; `ancestors: true` shows which scope won). Publishing a definition that references an entry with no value at any visible scope succeeds with a `CONFIG_ENTRY_UNRESOLVED` **warning** (in the create/update response `warnings[]`) — set the value and re-run, no republish needed. At runtime a missing referenced entry fails with a clear error naming it, never a silent `undefined`.

## Authoring shape vs engine shape

The definition the API takes (`WorkflowDefinition`) has `name` and `steps` required; `steps` is an **object keyed by step id** and edges are a `connections` array. Authoring YAML uses `steps:` as a LIST with optional `dependsOn:`. The agent normalizes before sending (the old `publish.sh` did this; nothing does it server-side):

1. `steps[]` → `{ "<id>": step, … }`.
2. Every `dependsOn: [a, b]` on step `s` → connections `{ "id": "dep_a_s", "from": "a", "to": "s" }`; skip pairs already in an explicit `connections`, and de-duplicate `from`+`to`.
3. Keep any explicit `connections`; drop nothing else.
4. Send JSON (camelCase). Parse the YAML yourself: "from the YAML, take …".

The schema says `triggers` sent by a client are discarded and rebuilt from steps of `type: trigger`, and step ids are alphanumeric (no hyphens). The scaffold templates use a top-level `triggers:` list and hyphenated ids, as `publish.sh` sent them. After a create, read the definition back (`np_read {entity: "workflows/definitions", id}`) and confirm the trigger is there; if it is missing or the create rejects an id, move the trigger into `steps` with `type: trigger` and drop hyphens from ids.

## Operations

Each user intent below maps to tool calls. `id` is a `wf_…` id or the workflow's client-chosen key.

### Sanity check ("ping")

1. `np_auth_status` — session and organization.
2. `np_list {entity: "workflows/metadata"}` — API version, plugin count, supported plugin types, features (`temporal`, `rbac`, `multiOrg`).
3. `np_list {entity: "workflows/plugins", filters: {limit: 1}}` — 200 means the engine accepts the session; 401 = token invalid/expired; 403 = identity lacks `plugin:read`.

### Plugins

- List: `np_list {entity: "workflows/plugins", filters: {type: "trigger|module|decider", q: "<substring>", limit: 200}}`. From the result, take per plugin `name`, `pluginType`, `category`, and the first ~80 chars of `semanticDescription` or `description`. When the user names a plugin without saying "describe", list first, then ask whether to drill in.
- Describe: `np_read {entity: "workflows/plugins", params: {name: "<name>"}}`. From the result, take `name`, `version`, `pluginType`, `category`, `description`, `semanticDescription`, `executeMode`, `configSchema`, `inputPorts`, `outputPorts`, `examples`.

### Workflows index

`np_list {entity: "workflows/definitions", filters: {limit: 200, offset: 0}}` → `{data, limit, offset, total}`. `limit` is a page size: compare `data` length with `total` before reporting a count, and page with `offset`. Records carry `id`, `key` (nullable), `name`; **no revision field**.

### Describe a workflow

1. `np_read {entity: "workflows/definitions", id}` → `{workflow, revision, resolvedVia}`. The record is nested under `.workflow`; the current revision number is `.revision.revision` (`.workflow` never has `latestRevision`). `description` and `key` are optional.
2. `np_list {entity: "workflows/definitions/revisions", params: {id}, filters: {limit: 20}}` — revisions.
3. `np_list {entity: "workflows/definitions/aliases", params: {id}}` — aliases with `triggerStates` (webhook URLs are recomputed on each read).
4. `np_list {entity: "workflows/triggers", filters: {workflowId: id, status: "live"}}` — trigger bindings with `runtimeMetadata.webhookUrl`. (Upstream filtered `status=active`; the catalog's values are `pending|live|failed|inactive`.)

A read failure comes back as an RFC 7807 problem (numeric `status` ≥ 400). Report it; don't render it as an empty list.

### Scaffold a starter YAML (trivial workflows only)

The agent returns the YAML in its answer; the user saves it (`needs CLI: local files` to write it). Templates: `hello-http` (default), `webhook-echo`, `signal-wait`, `claude-agent`.

1. `np_skill_read {name: "np-workflow", path: "docs/examples.md"}` and take the template's block.
2. Replace `WORKFLOW_ID` with the id and `WORKFLOW_NAME` with the id title-cased (dashes/underscores → spaces).
3. Show it, tell the user to review inputs and steps, then publish.

Grammar: `np_skill_read {name: "np-workflow", path: "docs/yaml-cheat.md"}`.

### Publish (YAML or definition → engine)

Writes; confirm with the user first. If the YAML hard-codes an `organizationId` that differs from the session's, remove it so the server takes it from the identity.

1. Normalize the YAML (section above).
2. Create or update:
   - New: `np_create {entity: "workflows/definitions", body: <definition>}`. The body IS the definition — do not wrap it. Response `{workflow: {id}, revision: {revision}, warnings}`.
   - Existing (`np_read` on the id succeeds): `np_update {entity: "workflows/definitions", id, body: {definition: <definition>, mode: "auto"}}` (PUT on purpose: a new version replaces the whole definition; `np_patch` on a definition only edits name, description, path and metadata). `mode`: `auto` (default; overwrites the latest revision unless an active alias points at it, then a new revision), `new-revision`, `overwrite`. With a `key` that doesn't exist yet, the PUT creates (201): a GitOps push needs no existence check.
   - From the response take the workflow id and revision number (`revision.revision`, or `revision`).
3. Surface `warnings[]` (`CONFIG_ENTRY_UNRESOLVED`: a referenced `secrets.X`/`vars.X` has no value — see `config set`).
4. Point the alias: `np_update {entity: "workflows/definitions/aliases", params: {id, alias}, body: {revision}}` (PUT: an alias has no PATCH) (default alias `live`; idempotent). If it answers 404, create it: `np_create {entity: "workflows/definitions/aliases", id, body: {name: alias, revision}}`. `latest` is reserved.
5. Unless the user asked not to activate: `np_create {entity: "workflows/definitions/aliases/activate", params: {id, alias}, body: {}}`. The call answers 200 even when a trigger failed to register and the alias rolls back to inactive: read `failedTriggers`.
6. Report webhook URLs: `np_list {entity: "workflows/triggers", filters: {workflowId: id, status: "live"}}`, take the rows of that alias (`aliasName`), `pluginType`, `triggerId`, `runtimeMetadata.webhookUrl` (or "(no public URL)"). No rows: the workflow may only have manual triggers.

On a 422 present `errors[]` to the user. Common causes: missing `name`/`steps`, unknown `pluginType`, an expression referencing a step that doesn't exist, missing `dependsOn` chain.

### Run (manual execution)

Writes; confirm first.

1. `np_create {entity: "workflows/definitions/execute", params: {id}, body: {alias: "live", inputs: {k: "v"}, idempotencyKey?}}`. Input values from the user are strings unless the trigger's `inputs` say otherwise. The catalog declares `alias`/`revision` as query params, which the write tools cannot send; the old skill sent `alias` in the body. After the call, check the execution's revision matches the alias, and tell the user if it ran `latest` instead.
2. Take the execution id from the response (`executionId` or `execution.id`).
3. Poll: `np_read {entity: "workflows/executions", id: <eid>}` until `status` is `completed`, `failed`, `cancelled` (or `timed_out`). There is no sleep tool: poll a few times, then hand back the id if it is still running.
4. Step summary: `np_list {entity: "workflows/executions/state", params: {id: <eid>}}`; per step take `status`, `id`, item count. For failed steps take `error.message`.

Cancel: `np_create {entity: "workflows/executions/cancel", params: {id: <eid>}, body: {reason}}`. Re-run: `np_create {entity: "workflows/executions/rerun", params: {id: <eid>}, body: {inputs?}}` (resuming `fromStep` is a query param the write tools cannot send).

### Fire a webhook ("trigger")

1. `np_list {entity: "workflows/triggers", filters: {workflowId: id, status: "live"}}`.
2. Pick the row with `aliasName` = the alias (default `live`), `pluginType` = `webhook`, and `triggerId` if the user gave one; take `runtimeMetadata.webhookUrl`. None: list what exists (`aliasName`, `pluginType`, `triggerId`) and check the alias is activated.
3. `needs CLI: HTTP POST` to that URL — no tool here can call it. Give the user the URL and the JSON body (`{}` by default) to send, with `Content-Type: application/json`; for signed webhooks (HMAC) they add the signature header (`X-Hub-Signature-256: …`) themselves. If the workflow has a manual trigger, "Run" above is the in-tool alternative.
4. The webhook response carries no executionId by design: find the run with `np_list {entity: "workflows/executions", filters: {workflowId: id, limit: 20}}`.

### Inspect executions

- List: `np_list {entity: "workflows/executions", filters: {workflowId?, status?, correlationKey?, startedAfter?, limit: 20}}` (newest first). Take `id`, `status`, `startedAt`, `workflowId`.
- One run: `np_read {entity: "workflows/executions", id: <eid>}` → take `id`, `workflowId`, `revision`, `status`, `startedAt`, `completedAt`, `error`. Then `np_list {entity: "workflows/executions/state", params: {id}}` for the per-step status, item counts and any step error, and `np_list {entity: "workflows/executions/pending_signals", params: {id}}` for the signal waits (`stepId`, `channel`).
- More detail: `workflows/executions/steps` (`params: {id}`, `filters: {include: "payloads"}` for full rows; `workflows/executions/steps` read with `params: {id, stepId}` for every attempt of one step), `workflows/executions/logs` (`params: {id}`; newest window first, page back with `filters: {cursor: nextCursor}`; `stepId` narrows), `workflows/executions/export` (whole run).
- Terminal executions are pruned after the deployment's retention window (default **7 days**) — an old execution returning 404 is expected, not a bug. Export what you need before it ages out.

### Signals

Resume a `signal-wait` step. Writes; confirm first.

- To one execution: `np_create {entity: "workflows/executions/signals", params: {id: <eid>, name: "<channel>"}, body: <payload>}` — the body is passed through verbatim as the signal payload; 409 if the execution is not waiting on that name.
- By correlation key (the execution was started with `correlationKey`): `np_create {entity: "workflows/signals", params: {name: "<name>"}, body: {correlationKey, workflowId, payload, startIfMissing?, startInputs?}}`.

A `signal-wait` step's `channel` is the `name` param here.

### Config: secrets & variables

Entries have a server-minted `cfg_…` id; a place is `path` (folder) XOR `workflow` (wf_ id or client key).

- List: `np_list {entity: "workflows/config", filters: {path: "/jira"}}` or `{workflow: "<ref>"}`; add `ancestors: true` for the whole chain — each row has its origin place and `effective` (winner vs shadowed): the effective view and the shadowing debugger in one. Var values show, secret values never.
- Get: `np_read {entity: "workflows/config", id: "<cfg_id>"}` (`value` only for vars).
- Set (idempotent create/rotate by name+place; writes): `np_create {entity: "workflows/config", body: {name, value, secret, path | workflow}}`. `name` (`^[A-Za-z_][A-Za-z0-9_]{0,127}$`) and `secret` are immutable: delete + recreate to change.
- Rotate: `np_patch {entity: "workflows/config", id: "<cfg_id>", body: {value}}`.
- Delete: `np_delete {entity: "workflows/config", id: "<cfg_id>"}`.

The value travels in the tool call, so it passes through this conversation (the old skill read it from stdin to keep it off argv and shell history). Before setting a credential: confirm the place with the user (folder for shared, workflow for one workflow), tell them the value goes through the session, offer that they set it themselves outside the chat (`needs CLI`), and NEVER echo the value back.

## Agent node (LLM agent)

To run an LLM agent inside a workflow, look for an agent plugin in the engine's catalog — typically **`claude-code-agent`** (Claude), with a generic `agent` plugin as the multi-provider reference. **Availability is per-deployment**, so discover it instead of assuming:

- `np_list {entity: "workflows/plugins", filters: {q: "agent"}}`
- `np_read {entity: "workflows/plugins", params: {name: "claude-code-agent"}}`

The descriptor's `configSchema` is **authoritative** — read it rather than hardcoding config. How the engine runs the agent (in-process, sandbox, which models, which credentials) is a **deployment concern of the engine**, not something this skill configures — if the plugin shows up in the list, you can use it.

Typical config on `claude-code-agent`: `systemPrompt` + `userPrompt` (required, free text with `${{ }}` expressions), `model`, `env` (credentials for the agent's tools, e.g. `${{ secrets.np_token }}`), `skillsEnabled` / `mcpServersEnabled`, `outputSchema` (optional — omit to get plain text under `result`), and `toolPlugins`. Start from the `claude-agent` template, then confirm the exact fields against the descriptor.

**Moving large data in/out of the agent**: on sandboxed deployments whose config schema shows `inputFiles`/`outputFiles`, declare payloads and artifacts as FILES and the engine moves the bytes mechanically — never ask the agent to relay a large payload through a prompt/tool-call or to copy a produced artifact into its structured output (models summarize, truncate, or mangle the escaping silently; measured). Rules, collision caveat (`outputSchema` beats a harvested file on a same-named key) and size caps: `np_skill_read {name: "np-workflow", path: "docs/yaml-cheat.md"}` § "Moving DATA in and out".

## Reference

Read with `np_skill_read {name: "np-workflow", path: "<path>"}`:

- `docs/api-shapes.md` — request/response shapes of the engine API, mapped to tool calls (ported).
- `docs/yaml-cheat.md` — YAML grammar, expressions, patterns, error handling and joins.
- `docs/state-and-persistence.md` — choosing between variables / nodeContext / catalog metadata / action items / config entries; the metadata-as-data-spine pattern for durable state.
- **Example corpus**: `github.com/nullplatform/workflows` — production-grade reference suites (cost tracking + right-sizing, progressive deploy, governance gates, AMI drift). Find the nearest suite and copy its patterns (streaming pagination, metadata spine, item idempotency, deciders/joins) instead of inventing. `needs CLI: git` to clone; otherwise the user pastes the files.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Workflow reads answer 404 "no route" | Wrong entity, e.g. `workflows` instead of `workflows/definitions` | There is no `workflows` resource; check `np_describe {entity: "workflows/definitions"}` |
| `np_auth_status` fails / 401 | Session invalid/expired | Re-authenticate the MCP session |
| Publish 422 | YAML failed validation | Fix `errors[]`; publish again |
| Publish 403 | Identity lacks `workflow:write` | Use an admin identity or update RBAC |
| No webhook for a trigger | Alias not activated, or trigger pluginType isn't `webhook` | Describe the workflow: alias state and `failedTriggers` |
| Execution stuck `running` | Waiting on a signal | `workflows/executions/pending_signals` shows the waits |
| Webhook returns `503 "trigger not started"` | Replica got a transient handler it didn't activate; or worker/api deployed from different commits | Trigger plugin must honor `handler.transient` in `start()`; deploy worker + api from the same commit |
| `CONNECTION_SOURCE_PORT_UNKNOWN` at run time (passed create-time validation) | Edge routed off a module plugin's non-default output port (e.g. signal-wait `timeout`); in-sandbox graph validation doesn't know module ports | Don't route off module ports — use `onTimeout: error` + `error_handling.fallback_step`. See yaml-cheat "Error handling & joins" |
| Execution failed, cause unclear | — | Read `error` on the execution record — it carries the real error type + message + graph-validation issues. A single resolve node joining success+failure edges deadlocks; use a dedicated resolve node per failure path (yaml-cheat) |
| Old execution 404s | Terminal executions pruned after the retention window (default 7 days) | Expected; export what you need before it ages out |
| Trigger shows "(no public URL)" after publish | Token-only webhook routing: registrations without a token have no URL | Re-activate the alias to mint one |
| Alias activation fails on a cron trigger | 6-field (seconds) cron expression — Temporal Schedules only accept 5 fields | Rewrite `config.schedule` as 5-field cron; see yaml-cheat "Cron triggers" |
| Publish returns `CONFIG_ENTRY_UNRESOLVED` | A referenced `secrets.X`/`vars.X` has no value at any visible place | Set the entry (Config: set) — no republish needed |
| `workflows/config` calls return 503 | Deployment has no NP storage backend configured (`WORKFLOW_NP_STORAGE_API_KEY` unset) | Deployment concern — flag it to the operator |
| Step failed with `CONFIG_ENTRY_UNRESOLVED` at runtime | Entry referenced by the step has no value visible to THIS workflow | List with `workflow: <ref>, ancestors: true` to see what resolves, then set at the right place |
