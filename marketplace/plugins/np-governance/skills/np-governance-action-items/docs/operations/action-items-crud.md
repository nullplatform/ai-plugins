# Action Items CRUD

How to operate action items with the `np_*` tools. The entities are `action_item` and the ones nested under it (`action_item/...`); the server resolves auth and URLs.

> **Identity**: the API resolves the actor from the token. Only two operations accept an identity override in the body, and only for callers with delegation rights (an agent acting on behalf of a user): `created_by` on create and the comment author. **Transitions** (`defer` / `reject` / `resolve` / `reopen` / `close`) have no reliable actor channel: the recorded identity is the token's. Run each transition under the token whose identity you want in the audit. (The public OpenAPI lists an optional `actor` field on some transitions; it is only honored with delegation rights, otherwise ignored.)

> **Approvals**: whether a `defer` / `reject` / `resolve` needs approval is decided by the **platform approvals service policy**, not by the item's `config`. When it does, the item lands in the matching `pending_*` status and this API neither approves nor denies. The consumer only polls the status with `np_read`: if approved it moves to the final state (`deferred` / `rejected` / `resolved`); if denied or cancelled it returns to `open` with an automatic reviewer comment.

Writes below need this connection's token to allow them; confirm with the user first.

## List

`np_list {entity: "action_item", filters: {...}}`

Declared filters: `nrn`, `status`, `status_not_in` (comma-separated), `category_id`, `priority`, `created_by`, `assignee_id`, `assigned`, `due_date_before`, `due_date_after` (ISO 8601), `min_value`, `max_value`, `sort` (`score|value|priority|createdAt|dueDate`, default `score`), `order` (`asc|desc`, default `desc`), `limit` (max 100, default 25), `offset`. Result: `{results, pagination}`.

- `metadata.<key>`, `labels.<key>`, `title` and repeated `status[]` are **not** declared by the public operation: the tool ignores them and says so. For several statuses use `status_not_in` for the complement; then narrow by `metadata`, `labels` or `title` (case-insensitive substring) from the result.
- The list endpoint filters by `category_id`, not by slug. To go from a slug to an id: `np_list {entity: "action_item_category", filters: {nrn}}` and take the `id` of the category whose `slug` matches.
- Wildcards and ancestors: `nrn` supports partial match.

## Get

`np_read {entity: "action_item", id}`

## Search by metadata (idempotency helper)

No server-side `metadata.*` filter. Procedure:
1. `np_list {entity: "action_item", filters: {nrn, status_not_in: "resolved,rejected,closed", limit: 100}}` (live states: `open`, `deferred`, `pending_*`). To include terminal ones too, drop `status_not_in`.
2. Page with `offset` while `pagination.total` is larger than what you have.
3. From the results, take items where `metadata.<key>` equals the value exactly (string comparison).

## Create

`np_create {entity: "action_item", body}`

Body: `nrn`, `title` (required); `category_id` or `category_slug` (one of them; not both); `created_by`, `description`, `priority` (`critical|high|medium|low`, default `medium`), `value` (number), `due_date` (`YYYY-MM-DD` or ISO date-time; prefer a date for calendar deadlines), `metadata` (object), `labels` (flat string map), `affected_resources` (max 50, e.g. `[{"type":"app","name":"api","permalink":"..."}]`), `references` (max 20, e.g. `[{"name":"CVE","permalink":"..."}]`), `config` (e.g. `{"max_deferral_days":90}`).

## Update fields

`np_patch {entity: "action_item", id, body}` with any subset of `title`, `description`, `priority`, `value`, `due_date`, `metadata`, `labels`, `affected_resources`, `references`, `config`. State transitions are **not** done here: use the action entities below.

## Defer

`np_create {entity: "action_item/defer", id, body: {defer_until, reason, category?}}`

`defer_until` is required (`YYYY-MM-DD` or ISO date-time; the response entity field is `deferred_until`). The public OpenAPI also requires `reason` (min 10 characters). `category` (free string 1-100) is only recorded in the audit log.

If the approvals policy requires it the item goes to `pending_deferral`; otherwise straight to `deferred`.

## Resolve

`np_create {entity: "action_item/resolve", id, body: {resolution?, evidence_url?, category?}}`

All fields optional. `resolution` is persisted as a comment and in the audit; `evidence_url` and `category` in the audit. Approvals required → `pending_verification`; otherwise `resolved` (sets `resolved_at`).

## Reject

`np_create {entity: "action_item/reject", id, body: {reason, category?}}`

`reason` is **required** (rejections must be justified; the public OpenAPI states min 20 characters, upstream max 2000) and persisted as a comment. Approvals required → `pending_rejection`; otherwise `rejected`.

## Reopen

`np_create {entity: "action_item/reopen", id, body: {}}`

From `rejected` or `deferred` (the public OpenAPI also lists `closed`) back to `open`; clears `resolved_at` and `deferred_until`. Requires the claim `governance:action_item:reopen`.

## Close

`np_create {entity: "action_item/close", id, body: {reason?}}`

Closes an `open` item ("cancelled" / "no longer applies"). `reason` is optional but **recommended**: it goes to the audit log. Requires `governance:action_item:close`. The public OpenAPI notes only the original creator can close.

## Assign / unassign

`np_create {entity: "action_item/assign", id, body: {user_id}}` and `np_create {entity: "action_item/unassign", id, body: {}}`. Only items still representing work can be assigned (`open`, `deferred`, `pending_*`); `resolved`/`rejected`/`closed` answer 400.

## Comments

- List: `np_list {entity: "action_item/comments", params: {id}}`. Take `{id, author, content, created_at}` from each.
- Add: `np_create {entity: "action_item/comments", id, body: {content}}` (markdown). The author comes from the token; an override only works with delegation rights.

## Audit log

`needs CLI: reading the audit log of an action item` — no tool does it yet (it has no entity in this server). Comments carry the reasons of `defer` / `reject` / `resolve`, and automatic comments record suggestion changes and reviewer decisions; use them as the trace.

## Reconcile

Not a single call. See `reconciliation-howto.md` for the procedure.
