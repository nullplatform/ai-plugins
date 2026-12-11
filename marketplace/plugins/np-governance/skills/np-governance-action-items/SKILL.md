---
name: np-governance-action-items
description: Operate on Nullplatform Governance Action Items - list, create, update action items, manage categories and suggestions. Includes patterns for idempotency, reconciliation, and executor agents. Use when the user wants to query, create, modify or analyze action items, categories, or suggestions, or build agent flows around them.
mcp:
  status: partial
  ported_from: a9155da
  needs_cli:
    - "action item audit log (GET /governance/action_item/:id/audit-logs): not reachable through np_list"
    - "full replace of an action item or a category (PUT /governance/action_item/:id, PUT /governance/action_item_category/:id): no np_update operation; np_patch edits the fields"
    - "deleting a suggestion (DELETE /governance/action_item/:id/suggestions/:sId): no np_delete operation on action_item/suggestions"
    - "metadata.* / labels.* / title / status[] filters on the action item list: the public list operation does not declare them, so they are ignored and the agent filters the result itself"
    - "long-running loops (executor polling, scheduled reconciliation): the agent runs one pass per request; a cron or a local process has to drive the repetition"
    - "reading a problems file (reconciliation input): the user pastes the JSON into the conversation"
  drop:
    - scripts/*.sh
---

# np-governance-action-items

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Operational skill for Nullplatform Governance Action Items: CRUD for action items, categories and suggestions, plus reusable patterns (idempotency, reconciliation, executor polling, hold detection). Everything goes through the `np_*` tools; the server handles auth, URLs and pagination.

Entities: `action_item`, `action_item_category`, and the nested `action_item/comments`, `action_item/suggestions`, plus the action entities listed below.

## Critical Rules

1. **Idempotency is mandatory** in any creation flow: before creating an action item, look for an existing one by `metadata.<key>` to avoid duplicates. See `docs/concepts/idempotency.md`.
2. **`metadata` vs `user_metadata`**: `metadata` is free-form (nested object) and only the agent edits it. `user_metadata` is flat key/value (scalar string/number/boolean/null, or arrays of scalars) and is edited by the human user. See `docs/concepts/metadata-vs-user-metadata.md` (read it with `np_skill_read {name: "np-governance-action-items", path: "docs/concepts/metadata-vs-user-metadata.md"}`).
3. **Reconciliation respects human decisions**: never close items in `deferred`, `pending_*` or created by other agents. See `docs/concepts/reconciliation.md`.
4. **Every action item belongs to an NRN**: the NRN defines ownership and permissions. Every list call should include `nrn`.
5. **Writes** (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user before any of them.

## Tool map

| Operation | Call |
|---|---|
| List action items | `np_list {entity: "action_item", filters: {nrn, status, category_id, priority, created_by, due_date_before, due_date_after, min_value, max_value, sort, order, limit, offset}}` |
| Get one | `np_read {entity: "action_item", id}` |
| Create | `np_create {entity: "action_item", body: {nrn, title, category_id \| category_slug, ...}}` |
| Update fields | `np_patch {entity: "action_item", id, body}` |
| Delete | `np_delete {entity: "action_item", id}` |
| Defer / resolve / reject / reopen / close | `np_create {entity: "action_item/defer" \| "action_item/resolve" \| "action_item/reject" \| "action_item/reopen" \| "action_item/close", id, body}` |
| Assign / unassign | `np_create {entity: "action_item/assign", id, body: {user_id}}` / `"action_item/unassign"` |
| Comments | `np_list {entity: "action_item/comments", params: {id}}` / `np_create {entity: "action_item/comments", id, body: {content}}` |
| Audit log | needs CLI: not available (see gaps) |
| Categories | `np_list` / `np_read` / `np_create` / `np_patch` / `np_delete` on `action_item_category` |
| List suggestions | `np_list {entity: "action_item/suggestions", params: {id: <action_item_id>}}` |
| Get suggestion | `np_read {entity: "action_item/suggestions", params: {actionItemId, id}}` |
| Create suggestion | `np_create {entity: "action_item/suggestions", id: <action_item_id>, body: {owner, ...}}` |
| Approve / reject | `np_create {entity: "action_item/suggestions/approve" \| "action_item/suggestions/reject", params: {actionItemId, id}, body: {}}` |
| Mark applied / failed | `np_create {entity: "action_item/suggestions/applied" \| "action_item/suggestions/failed", params: {actionItemId, id}, body: {execution_result}}` |
| Retry failed / edit `user_metadata` | `np_patch {entity: "action_item/suggestions", params: {actionItemId, id}, body: {status: "approved", user_metadata?}}` |

`np_describe {entity}` lists the path params and `include_body_schema: true` the body of any of these. Use it when a call is rejected.

The upstream helpers map to prose procedures, not tools: idempotency search, `ensure_category`, executor polling, hold detection and reconciliation are described step by step in the docs below.

## Documentation

Read with `np_skill_read {name: "np-governance-action-items", path: "<path>"}`.

### Concepts
- `docs/concepts/model.md`
- `docs/concepts/lifecycle.md`
- `docs/concepts/idempotency.md`
- `docs/concepts/reconciliation.md`
- `docs/concepts/categories.md`
- `docs/concepts/suggestions.md`
- `docs/concepts/metadata-vs-user-metadata.md`
- `docs/concepts/confidence-levels.md`
- `docs/concepts/permissions-matrix.md`

### Operations
- `docs/operations/action-items-crud.md`
- `docs/operations/categories-crud.md`
- `docs/operations/suggestions-crud.md`
- `docs/operations/executor-patterns.md`
- `docs/operations/reconciliation-howto.md`
- `docs/operations/troubleshooting.md`

## Quick Examples

### List open action items in an NRN
`np_list {entity: "action_item", filters: {nrn: "organization=1", status: "open", limit: 25}}`

### Create with idempotency
1. `np_list {entity: "action_item", filters: {nrn: "organization=1", status_not_in: "resolved,rejected,closed", limit: 100}}`. From the result, take the items whose `metadata.cve_id` equals `CVE-2024-1234` (the list cannot filter on `metadata.*`; page with `offset` if `pagination.total` exceeds the page).
2. If none matches, confirm with the user and create:
   `np_create {entity: "action_item", body: {nrn: "organization=1", title: "CVE-2024-1234 in lodash", category_slug: "security-vulnerability", priority: "critical", created_by: "agent:vuln-scanner", metadata: {cve_id: "CVE-2024-1234", cvss_score: 8.5}}}`

### Suggestion lifecycle
1. The detector creates the suggestion:
   `np_create {entity: "action_item/suggestions", id: "<id>", body: {owner: "executor:pr-creator", confidence: 0.95, metadata: {action_type: "dependency_upgrade", package: "lodash", to_version: "4.17.21"}, user_metadata: {target_branch: "main", auto_merge: "false"}}}`
2. A human approves:
   `np_create {entity: "action_item/suggestions/approve", params: {actionItemId: "<id>", id: "<sId>"}, body: {}}`
3. The executor reports success:
   `np_create {entity: "action_item/suggestions/applied", params: {actionItemId: "<id>", id: "<sId>"}, body: {execution_result: {success: true, message: "PR created", details: {pr_url: "..."}}}}`

## Authentication

The server holds the session. Check it with `np_auth_status`. Required permissions: `governance:action_item:list/read/create/update/delete/defer/reject/resolve/reopen/close`, `governance:action_item:suggestion:create/update/delete/approve/reject/execute`, `governance:action_item:category:list/read/create/update/delete`. See `docs/concepts/permissions-matrix.md` for the full set and a sample role.
