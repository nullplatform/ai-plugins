# Permissions Matrix

Governance endpoints require specific JWT claims in the token. If the token lacks the claim, the endpoint answers 401/403.

## Required claims

### Action items

| Claim | Required for |
|-------|--------------|
| `governance:action_item:list` | `np_list {entity: "action_item"}` |
| `governance:action_item:read` | `np_read {entity: "action_item", id}`, `np_list {entity: "action_item/comments", params: {id}}`, `np_list {entity: "action_item/suggestions", params: {id}}`, and reading the audit log (no tool reaches it) |
| `governance:action_item:create` | `np_create {entity: "action_item", body}` |
| `governance:action_item:update` | `np_patch {entity: "action_item", id, body}`, a full replace of the item (no tool: `np_update` has no operation on `action_item`), `np_create {entity: "action_item/comments", id, body}` (edit fields and comment; it does **not** change the status) |
| `governance:action_item:delete` | `np_delete {entity: "action_item", id}` |
| `governance:action_item:defer` | `np_create {entity: "action_item/defer", id, body}` |
| `governance:action_item:reject` | `np_create {entity: "action_item/reject", id, body}` |
| `governance:action_item:resolve` | `np_create {entity: "action_item/resolve", id, body}` |
| `governance:action_item:reopen` | `np_create {entity: "action_item/reopen", id, body}` |
| `governance:action_item:close` | `np_create {entity: "action_item/close", id, body}` |

> Status transitions are done only with the action endpoints (`defer` / `reject` / `resolve` / `reopen` / `close`); changing `status` via `PATCH` / `PUT` is denied with **401** (see `lifecycle.md`); the auth stack maps every authorization denial to 401, not 403. Approval decisions are managed by the platform approvals service.

### Suggestions

| Claim | Required for |
|-------|--------------|
| `governance:action_item:suggestion:create` | `np_create {entity: "action_item/suggestions", id, body}` |
| `governance:action_item:suggestion:update` | `np_patch {entity: "action_item/suggestions", params: {actionItemId, id}, body}` (includes approve/reject/applied/failed) |
| `governance:action_item:suggestion:delete` | Deleting a suggestion (no tool: `np_delete` has no operation on `action_item/suggestions`) |
| `governance:action_item:suggestion:approve` | `np_create {entity: "action_item/suggestions/approve", params: {actionItemId, id}, body: {}}` |
| `governance:action_item:suggestion:reject` | `np_create {entity: "action_item/suggestions/reject", params: {actionItemId, id}, body: {}}` |
| `governance:action_item:suggestion:execute` | `np_create {entity: "action_item/suggestions/applied", params: {actionItemId, id}, body}` and `np_create {entity: "action_item/suggestions/failed", params: {actionItemId, id}, body}` |

### Categories

| Claim | Required for |
|-------|--------------|
| `governance:action_item:category:list` | `np_list {entity: "action_item_category"}` |
| `governance:action_item:category:read` | `np_read {entity: "action_item_category", id}` |
| `governance:action_item:category:create` | `np_create {entity: "action_item_category", body}` |
| `governance:action_item:category:update` | `np_patch {entity: "action_item_category", id, body}`, and a full replace of the category (no tool: `np_update` has no operation on `action_item_category`) |
| `governance:action_item:category:delete` | `np_delete {entity: "action_item_category", id}` |

## Minimum permissions per role

### Detector agent (read + create + comment + close)

```yaml
- governance:action_item:list
- governance:action_item:read
- governance:action_item:create
- governance:action_item:update           # to add comments
- governance:action_item:close            # to auto-close obsolete items in reconciliation
- governance:action_item:suggestion:create
- governance:action_item:category:list
- governance:action_item:category:create  # optional, if it auto-creates categories
```

### Executor agent (read + update suggestions + comment)

```yaml
- governance:action_item:list
- governance:action_item:read
- governance:action_item:update                 # to add comments
- governance:action_item:suggestion:update      # for applied/failed
- governance:action_item:resolve                # to mark executed items as resolved
```

### Human operator (full)

```yaml
- governance:action_item:*
- governance:action_item:suggestion:*
- governance:action_item:category:*
```

## How to verify your claims

If a call fails with 401/403, first check the session: `np_auth_status`. It reports whether the session is usable and which organization it is bound to; it does not reveal the token or its claims (needs CLI: a JWT decoder to inspect them). If the token lacks the `governance:*` claims, ask the organization admin to add them to the role of the API key or user.

## NRN-based authorization

The claims alone are not sufficient: besides having the claim, the token must have access to the **NRN** of the action item. E.g. to list items of `organization=1:account=2`, the token needs access to that NRN or an ancestor.

The NRN is validated on every request:
- On GETs it comes as the `nrn` query param
- On POSTs it comes in the body `{"nrn": "..."}`
- On PATCH/DELETE the system reads the NRN of the resource being modified
