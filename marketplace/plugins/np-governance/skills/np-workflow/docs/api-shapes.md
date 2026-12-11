# Workflow Engine REST API — quick reference

Request/response shapes of the engine API and the `np_*` call for each operation. Terse on purpose.

## Authentication and paths

The server authenticates every call with the MCP session and locates the engine itself. Nothing to configure, no token handling, no base path. A self-hosted engine behind another URL is not reachable from here (`needs CLI`). `np_list {entity: "workflows/metadata"}` is the engine's capabilities snapshot (anonymous upstream).

Entities are `workflows/<resource>[/<sub-resource>]`: the aliases of a definition are `np_list {entity: "workflows/definitions/aliases", params: {id}}`. Ids go in `params` (`id`, `alias`, `revision`, `name`, `stepId`); a single `id` may go in `id`. `np_describe {entity}` lists them. `workflows` alone is not an entity — passing `workflows` as the entity fails.

## Discovery

| Operation | Tool call | Purpose |
|---|---|---|
| Read the engine metadata | `np_list {entity: "workflows/metadata"}` | Capabilities snapshot |
| List plugins | `np_list {entity: "workflows/plugins", filters: {type, q, limit, offset}}` | Plugin descriptors |
| Describe a plugin | `np_read {entity: "workflows/plugins", params: {name}}` | One descriptor (configSchema, examples, ports, executeMode) |
| List triggers | `np_list {entity: "workflows/triggers", filters: {workflowId, status}}` | Trigger bindings with `runtimeMetadata.webhookUrl`. `status`: `pending`, `live`, `failed`, `inactive` |

## Workflow refs: `wf_` ids vs client keys

Every `id` for `workflows/definitions*` resolves deterministically (never a fallback chain):

- `wf_…` → server-minted immutable id (returned on create; safe in URLs/UI).
- lowercase slug matching `^[a-z0-9][a-z0-9-]{0,62}$` → the **client-chosen key** from the definition (`key:` field), org-scoped. `np_update` on a key **upserts**: creates on first push, new revision after — ideal for GitOps.
- anything else → legacy id lookup.

The alphabets are disjoint (keys have no underscore/uppercase), so a ref is never ambiguous.

## Authoring + publishing

Writes need this connection's token to allow them; confirm with the user first.

| Operation | Tool call | Body | Purpose |
|---|---|---|---|
| List definitions | `np_list {entity: "workflows/definitions", filters: {limit, offset}}` | — | List → `{ data: [...], limit, offset, total }` |
| Create a definition | `np_create {entity: "workflows/definitions", body}` | the definition itself, unwrapped | Create at revision 1 |
| Push a new version | `np_update {entity: "workflows/definitions", id, body}`: PUT on purpose, a new version replaces the definition (`np_patch` edits only metadata) | `{ definition, mode? }` (or the bare definition) | New version. `mode`: `auto` (default: overwrite latest unless an active alias points at it, then new revision), `new-revision`, `overwrite` |
| Edit a definition's record | `np_patch {entity: "workflows/definitions", id, body}` | `{ name?, description?, path?, metadata?, nrn? }` | Record fields, no revision |
| Delete a definition | `np_delete {entity: "workflows/definitions", id}` | — | Soft delete, with revisions and aliases |
| Read a definition | `np_read {entity: "workflows/definitions", id}` | — | `{ workflow, revision, resolvedVia }` (below). Latest only from here; `revision` / `alias` are query params `np_read` cannot send: read a specific revision below |
| List revisions | `np_list {entity: "workflows/definitions/revisions", params: {id}, filters: {includeDefinition, limit, offset}}` | — | Revisions |
| Read one revision | `np_read {entity: "workflows/definitions/revisions", params: {id, revision}}` | — | One revision with its definition |
| List aliases | `np_list {entity: "workflows/definitions/aliases", params: {id}}` | — | Aliases + `triggerStates` |
| Create an alias | `np_create {entity: "workflows/definitions/aliases", id, body}` | `{ name, revision }` | Create an alias (`latest` reserved) |
| Repoint an alias | `np_update {entity: "workflows/definitions/aliases", params: {id, alias}, body}`: an alias has no PATCH | `{ revision }` | Repoint an alias (idempotent) |
| Delete an alias | `np_delete {entity: "workflows/definitions/aliases", params: {id, alias}}` | — | Not `latest` |
| Activate an alias | `np_create {entity: "workflows/definitions/aliases/activate", params: {id, alias}, body: {}}` | `{}` | Register triggers. 200 even if a trigger failed (alias rolls back): check `failedTriggers` |
| Deactivate an alias | `np_create {entity: "workflows/definitions/aliases/deactivate", params: {id, alias}, body: {}}` | `{}` | Tear down triggers |
| Validate a definition | `np_create {entity: "workflows/definitions/validate", params: {id}, body}` | the definition | Dry run, no writes; always 200, read `valid` / `errors` |

### Definition response envelopes

The list and single-item reads do **not** share a shape — verified against the engine on 2026-08-27.

`np_list {entity: "workflows/definitions"}` — paginated envelope; `limit` is a page size, so compare the length of `data` against `total` before reporting a count:

```json
{ "data": [ { "id": "wf_…", "key": "deploy-change-analysis", "name": "…",
              "organizationId": "4", "nrn": "…", "path": "/", "description": null,
              "metadata": {}, "createdAt": "…", "updatedAt": "…" } ],
  "limit": 200, "offset": 0, "total": <n> }
```

List records carry `key` (nullable) but **no revision field** — there is no `latestRevision` on a list record, so a column bound to it renders empty for every row.

`np_read {entity: "workflows/definitions", id}` — the record is nested under `.workflow`, with the resolved revision alongside it. Reading `id`/`name` off the top level yields `null`:

```json
{ "workflow":  { "id": "wf_…", "name": "…", "organizationId": "4",
                 "nrn": "…", "path": "/", "createdAt": "…", "updatedAt": "…",
                 "key": "…", "description": "…" },   // key/description: optional
  "revision":  { "workflowId": "wf_…", "revision": 7, "createdBy": "…",
                 "createdAt": "…", "definition": { … } },
  "resolvedVia": "latest" }
```

`.workflow` **never** carries `latestRevision` — the current revision number is `.revision.revision`, which is always present.

The engine omits some fields per record rather than sending them null, so `.workflow`'s key set varies. Across 11 sampled definitions in one org:

| Field on `.workflow` | Present |
|---|---|
| `id`, `name`, `nrn`, `organizationId`, `path`, `createdAt`, `updatedAt` | always |
| `description` | 6 / 11 |
| `key` | 3 / 11 |
| `latestRevision` | 0 / 11 — never |

Treat `description` and `key` as **optional**: read them with a default rather than assuming either the presence or the absence seen on one record. Presence does not track the list record either — a definition can carry a `description` in the list and omit it in the single read.

A publish is the orchestration of:

1. create (`np_create`) or update (`np_update`) → returns the workflow id and revision
2. repoint the alias with the revision → idempotent
3. activate the alias → idempotent

## Execution lifecycle

| Operation | Tool call | Body | Purpose |
|---|---|---|---|
| Start an execution | `np_create {entity: "workflows/definitions/execute", params: {id}, body}` | `{ alias?, inputs?, correlationKey?, idempotencyKey? }` | Start. Catalog lists `alias` / `revision` as query params, which write tools cannot send; the old skill put `alias` in the body — confirm the run's revision |
| List executions | `np_list {entity: "workflows/executions", filters: {workflowId, status, correlationKey, startedAfter, limit, offset}}` | — | List (newest first). `status`: `pending`, `running`, `completed`, `failed`, `cancelled`, `timed_out` |
| Read an execution | `np_read {entity: "workflows/executions", id}` | — | Lifecycle record; large snapshots omitted (`finalSnapshotBytes`) |
| Read the live state | `np_list {entity: "workflows/executions/state", params: {id}}` | — | Live step state, outputs, variables, pending waits; storage-backed once finished |
| List step attempts | `np_list {entity: "workflows/executions/steps", params: {id}}` | — | Step attempts, live-reported as they start/complete |
| Read one step | `np_read {entity: "workflows/executions/steps", params: {id, stepId}}` | — | Every attempt of one step, full payloads |
| Read the logs | `np_list {entity: "workflows/executions/logs", params: {id}, filters: {limit, cursor, stepId}}` | — | Newest window first; page back with `nextCursor` |
| Export a run | `np_list {entity: "workflows/executions/export", params: {id}}` | — | Whole run as NDJSON |
| List pending signals | `np_list {entity: "workflows/executions/pending_signals", params: {id}}` | — | Signal waits the run is parked on (`pending-signals` with a hyphen is a deprecated alias) |
| Signal one execution | `np_create {entity: "workflows/executions/signals", params: {id, name}, body}` | the payload, verbatim | Resume a signal-wait; 409 if not waiting on `name` |
| Signal by correlation key | `np_create {entity: "workflows/signals", params: {name}, body}` | `{ correlationKey, workflowId, payload?, aliasName?, revision?, startIfMissing?, startInputs? }` | Signal by correlation key |
| Cancel an execution | `np_create {entity: "workflows/executions/cancel", params: {id}, body}` | `{ reason? }` | Cancel |
| Rerun an execution | `np_create {entity: "workflows/executions/rerun", params: {id}, body}` | `{ inputs? }` | New run of the same revision (`fromStep` is a query param write tools cannot send) |

A `signal-wait` step's `channel` is the `name` param.

Executions are subject to a **retention window** (deployment-configured, default 7 days): terminal executions plus their steps/logs are pruned after it. Trigger steps run in-sandbox and produce no step rows — a missing trigger row in the steps list is expected.

## Config (secrets + variables)

Referenced from YAML as `${{ secrets.NAME }}` / `${{ vars.NAME }}`. Entries are addressed by a server-minted `cfg_…` id; the pair (name, place) is unique, where the place is a folder `path` XOR a `workflow` ref (wf_ id or client key). Precedence `workflow → deepest folder → ancestors → /`.

| Operation | Tool call | Body | Purpose |
|---|---|---|---|
| Set an entry | `np_create {entity: "workflows/config", body}` | `{ name, value, secret, path\|workflow }` | Idempotent upsert by (name, place): 201 created / 200 rotated. `secret` + `name` immutable |
| Read an entry | `np_read {entity: "workflows/config", id}` | — | One entry; `value` only for vars (secrets are write-only) |
| Rotate an entry | `np_patch {entity: "workflows/config", id, body}` | `{ value }` | Rotate by id |
| Delete an entry | `np_delete {entity: "workflows/config", id}` | — | Remove (bodyless 204 on success) |
| List the entries of a folder | `np_list {entity: "workflows/config", filters: {path: "/jira"}}` | — | Entries DEFINED at that folder |
| List the entries of a workflow | `np_list {entity: "workflows/config", filters: {workflow: "<ref>"}}` | — | Entries DEFINED at that workflow |
| List the whole chain | add `ancestors: true` to `filters` | — | The whole chain (works on BOTH axes), each row with its origin place + `effective: true\|false` (winner vs shadowed) |

Resolving an execution's config at runtime is for the execution service token only and has no tool. A 503 on these calls ⇒ the deployment has no NP storage backend configured.

## Webhooks

Webhook triggers expose their public URL via `runtimeMetadata.webhookUrl` on the trigger binding once the alias is activated. The URL is **token-bearing and alias-scoped**: `…/<wfId>-<slug>/<alias>/<token>` where the trailing segment is an opaque capability token minted at activation (the routing is token-only — the id/slug segments are cosmetic, and a registration without a token has NO reachable URL until its alias is re-activated). `live` and `test` aliases of the same workflow get different URLs. POST to the URL with whatever body the trigger expects (`needs CLI: HTTP POST` — no tool calls it); the engine creates an execution asynchronously and the webhook response carries no executionId.

## Common errors

| Status | Meaning |
|---|---|
| 401 | Session missing / invalid / expired |
| 403 | Session is valid but the identity lacks the action's permission |
| 404 | Workflow id, alias, revision, or execution not found |
| 409 | Idempotency conflict (e.g. re-activating with a different revision), or a signal to an execution not waiting on it |
| 422 | Definition failed schema validation; inspect `errors[]` |
| 503 | Route requires a runtime collaborator (executor/triggerManager) that isn't wired |

Bodies are RFC 7807 Problem Details:

```json
{
  "type": "https://workflow.nullplatform.com/problems/validation-failed",
  "title": "Validation failed",
  "status": 422,
  "detail": "...",
  "errors": [{ "path": "steps.0.pluginType", "message": "required" }]
}
```
