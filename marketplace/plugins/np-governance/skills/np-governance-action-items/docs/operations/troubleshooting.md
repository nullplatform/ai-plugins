# Troubleshooting

## Auth errors (401/403)

### Symptom
```
{"error":"Unauthorized"} or {"error":"Forbidden: missing claim governance:..."}
```

### Probable cause
1. The server has no session or it expired
2. The token lacks `governance:*` claims
3. The token has no access to the NRN of the resource

### Fix
Call `np_auth_status` to see whether the session is usable and which organization it is bound to. It never shows credential material, so decoding the token's claims (needs CLI: a JWT decoder) is not possible here; ask the organization admin for the permissions listed in `concepts/permissions-matrix.md`.

### 401 when changing `status` by PATCH/PUT

`status` is not modified through `PATCH` / `PUT`: the API denies with **401**, even if the token has `governance:action_item:update` (the auth stack maps every authorization denial to 401, not 403). Do status transitions with the action entities: `action_item/defer`, `action_item/resolve`, `action_item/reject`, `action_item/close`, `action_item/reopen` via `np_create`.

### 401 on reopen / close

`reopen` and `close` need their own claims: `governance:action_item:reopen` and `governance:action_item:close`. Without them the call is denied with **401** (not 403). The `governance:action_item:update` claim is **not** enough for these transitions (it only edits data fields and adds comments). See `concepts/permissions-matrix.md`.

---

## Endpoint not found (404)

### Symptom
```
{"error":"Not Found"} on any action_item call
```

### Probable causes

**A. The governance entities answer 404 while other entities respond**: the gateway does not route the governance operations yet (the deploy may be incomplete). Verify with `np_list {entity: "action_item", filters: {limit: 1}}`. If it answers 404 consistently on governance while other entities respond OK, the gateway routing has not been deployed. Wait for the deploy or escalate to the team.

**B. The action item does not exist**: 404 on an `np_read` of a specific id means the id is invalid or the item was deleted.

**C. Category not found on create**: if you pass `category_slug` and the category does not exist in the NRN. Fix: create it with the ensure procedure (`categories-crud.md`) first.

**D. Approving or denying an action item answers 404**: `action_item` has no approve or deny operation in this API. The approval flow is completed by the **platform approvals service**; this API exposes no approve/deny. A consumer only polls the status with `np_read`. See `concepts/lifecycle.md`.

---

## Validation errors (400)

### Symptom
```
{"error":"Validation failed: <field>"}
```

### Common cases

**Reject without `reason`**:
```
"error":"Validation failed: reason"
```

`reason` is **required** on reject. Always pass it: `np_create {entity: "action_item/reject", id, body: {reason: "<justification>"}}`. A reject without `reason` returns 400. The public OpenAPI also states a minimum length (20 characters for reject, 10 for defer): a shorter one is also a 400.

**`user_metadata` with non-scalar types**:
```
"error":"user_metadata.changes: must be string, number, boolean or null"
```

Move the field to `metadata` (which accepts objects/arrays).

**Invalid NRN**:
```
"error":"Invalid NRN format"
```

The NRN must follow `organization=N[:account=N[:namespace=N[:application=N]]]`.

**Category with invalid parent**:
```
"error":"parent category cannot have a parent (max 2 levels)"
```

The hierarchy is at most 2 levels. The parent you passed already has a parent.

**Affected resources > 50**:
```
"error":"affected_resources: maximum 50 items allowed"
```

Group the resources if you have more than 50.

**Rejected as invalid by the tool**: `np_describe {entity, include_body_schema: true}` shows the body the operation expects.

---

## Conflict (409) on create

### Symptom
```
{"error":"category with this name already exists in this NRN"}
```

### Cause
`UNIQUE(name, nrn)` constraint on categories.

### Fix
Use the ensure procedure (search by `name`, then create) instead of a direct create. See `categories-crud.md`.

---

## Lifecycle errors

### "Cannot transition from <state> to <state>"

Transitions are restricted. See `concepts/lifecycle.md`. Valid examples:
- `open → resolved` ✓
- `deferred → open` (via reopen) ✓
- `resolved → open` ✗ (terminal: create a new item)
- `closed → open`: terminal per the upstream rules; the public OpenAPI describes reopen as also accepting `closed`, so check with `np_describe {entity: "action_item/reopen"}`

### "Cannot defer: max_deferral_count reached"

The category has `max_deferral_count` and the item reached the limit. It cannot be deferred again. Resolve or reject.

### "Cannot defer: deferral period exceeds max_deferral_days"

The `defer_until` date is further than the category allows. Adjust the date or ask the admin to change the category config.

---

## Item "stuck" in `pending_*`

### Symptom

An item is in `pending_deferral` / `pending_verification` / `pending_rejection` and does not move.

### Cause

There is a pending approval request in the **platform approvals service**. The transition (`deferred` / `resolved` / `rejected`) completes when the reviewer approves or denies; the consumer cannot trigger it.

### Fix

This API does not unblock the item: no approve/deny endpoints exist here. Poll the status with `np_read {entity: "action_item", id}` and wait for the outcome:
- **Approved** → final state (`deferred` / `resolved` / `rejected`).
- **Denied or cancelled** → back to `open` with an automatic reviewer comment.

---

## Suggestion lifecycle errors

### "Cannot approve: suggestion is in <state>"

Only `pending` or `failed` can be approved. In `applied`/`rejected`/`expired` it is already terminal and cannot change.

### "user_metadata is locked in <state>"

`user_metadata` is only editable in `pending` and `failed`. In `approved` and the terminal states it cannot change.

### "execution_result is required for status applied|failed"

When you report `applied` or `failed`, `execution_result` (JSON with `success`, `message`, `details`) is required. Pass it in the body of `action_item/suggestions/applied` or `action_item/suggestions/failed`.

---

## Performance

### "`np_list {entity: "action_item"}` is slow"

Probable causes:
- Queries without an NRN filter (scans the whole org)
- `limit` too high (recommended max: 100)

Fixes:
- Always filter by a specific NRN
- Paginate (`offset` + `limit`)
- Filter by `status` (default returns only active ones)

---

## Reconciliation issues

### "Closed items reappear after the next scan"

If you auto-closed an item and the scanner detects it again on the next run, a new item is created (the old one is not reopened; that is the convention). If you are creating duplicates:

1. Check that the metadata key really identifies the problem uniquely (no timestamps, random ids, etc.)
2. Do a dry run to see what decisions the reconciler makes (`reconciliation-howto.md`)

### "Auto-closed an item I deferred"

A bug. The reconciler must respect `deferred` (and `pending_*`). Check that:
- The item's `created_by` equals the `agent_id`
- The reconciler's live-item fetch includes `deferred` (it does when using `status_not_in: "resolved,rejected,closed"`)

Report it to the team if it happens.
