# Lifecycle: Action Items

## States (enum)

| Status | Description |
|--------|-------------|
| `open` | Initial state, in progress |
| `pending_deferral` | Waiting for approval to defer (when the approvals service policy requires it) |
| `deferred` | Deferred until `deferred_until`. When it expires it does NOT reopen by itself unless the platform has the expiration job active (see note below); otherwise it stays `deferred` until a manual `reopen` |
| `pending_verification` | Waiting for verification before being marked resolved (when the approvals service policy requires it) |
| `resolved` | Resolved successfully. Sets `resolved_at`. Terminal |
| `pending_rejection` | Waiting for approval to reject (when the approvals service policy requires it) |
| `rejected` | Rejected on purpose. Terminal |
| `closed` | Closed by its creator (the "no longer applies" flow). Terminal |

## Valid transitions

```
                  ┌──────────────────────────────────────────┐
                  │                                          │
                  v                                          │
    ┌────────────────────────────┐                          │
    │  open                       │◄─── reopen ───┐          │
    └────┬───────┬────────┬───────┘                │          │
         │       │        │                        │          │
         v       v        v                        │          │
  pending_  pending_   pending_                deferred   rejected
  deferral  verif.    rejection                   │
     │         │           │
     v         v           v
  deferred  resolved   rejected
  (auto                          
   reopen)
```

### Detail per flow

Transitions are triggered **only** with the action calls: `np_create {entity: "action_item/defer" | "action_item/reject" | "action_item/resolve" | "action_item/reopen" | "action_item/close", id, body}` (writes need this connection's token to allow them; confirm with the user first). Whether a `defer` / `reject` / `resolve` requires approval is decided by the **platform approvals policy**, not by the item's `config`. When approval is required, the action leaves the item in the matching `pending_*` and creates an approval request; when the reviewer decides, the platform completes the flow: the item transitions, the reviewer is recorded as `actor` in the audit log and their message (`review_message`) is recorded as a comment and audit detail. An agent/consumer **cannot approve or deny** through this API: it can only read the status with `np_read {entity: "action_item", id}` and wait.

In `defer` / `reject` / `resolve`, the optional `category` field (free string 1-100) is recorded only in the audit log; it does not affect state logic.

**Defer (request)**:
1. `np_create {entity: "action_item/defer", id, body: {defer_until, reason, category?}}`. `defer_until` accepts `date` (`YYYY-MM-DD`) or `date-time`. The public OpenAPI requires `reason` (min 10 characters).
2. If the approvals policy requires it → status becomes `pending_deferral` and an approval request is created.
3. Otherwise → status goes straight to `deferred`, sets `deferred_until`, increments `deferral_count`. If `reason` was given, it is also persisted as a comment.
4. Validations: `config.max_deferral_count` and `config.max_deferral_days` (both in force) cannot be exceeded.

**Defer (approval)**:
- Completed by the platform when the reviewer decides (see above).
- Approved → `deferred` (sets `deferred_until`, increments `deferral_count`). If the reviewer left a `review_message`, it is a comment and in the audit.
- Denied or cancelled → back to `open` with an automatic comment: the reviewer's `review_message` or, if none, a fixed fallback (`Deferral request was denied during approval.` / `Deferral request was withdrawn before approval.`).

**Auto-reopen of deferred**:
- Reopening on expiry (`status=deferred` with `deferred_until <= NOW()` → `open`, audit action `deferral_expired`) exists in the API as an operation (`reopenExpiredDeferrals`) but **no scheduler inside the service triggers it**: it depends on an external platform job that calls it. If that job is not active in your deployment, deferred items do NOT return to `open` by themselves: reopen them with `np_create {entity: "action_item/reopen", id, body: {}}`. Confirm with the platform team whether the job runs in your environment.

**Resolve (request)**:
- `np_create {entity: "action_item/resolve", id, body: {resolution?, evidence_url?, category?}}`: no required fields; strict body (extra keys → 400). `resolution` is also persisted as a comment.
- If the approvals policy requires it → `pending_verification`.
- Otherwise → `resolved` directly, sets `resolved_at`.

**Resolve (approval)**:
- Completed by the platform when the reviewer decides (see above).
- Approved → `resolved` (sets `resolved_at`).
- Denied or cancelled → back to `open` with an automatic comment (the reviewer's `review_message` or the Resolution fallback).

**Reject (request)**:
- `np_create {entity: "action_item/reject", id, body: {reason, category?}}`: **`reason` is required** (1-2000 chars upstream; the public OpenAPI states min 20) and is persisted as a comment.
- If the approvals policy requires it → `pending_rejection`.
- Otherwise → `rejected` directly.

**Reject (approval)**:
- Completed by the platform when the reviewer decides (see above).
- Approved → `rejected`.
- Denied or cancelled → back to `open` with an automatic comment (the reviewer's `review_message` or the Rejection fallback).

**Reopen** (manual):
- `np_create {entity: "action_item/reopen", id, body: {}}` from `rejected` or `deferred` → `open` (the public OpenAPI also lists `closed`). The actor comes from the token. Clears `resolved_at` and `deferred_until`.

**Close**:
- `np_create {entity: "action_item/close", id, body: {reason?}}` from `open` → `closed`. `reason` is recorded in the audit log. Sets `resolved_at`. Terminal.

### Status changes: only via action calls

State transitions are done **exclusively** with the action calls above. An attempt to change `status` via `np_patch` on the item is denied with **401** (the auth stack maps every authorization denial to 401, not 403). The `governance:action_item:update` claim is enough to edit fields and add comments, but **not** to change the status.

## Terminal states

`resolved`, `rejected`, `closed`. No outgoing transition is allowed except `reopen` (rejected/deferred → open).

## Audit log

Every transition is recorded automatically in `audit_logs`. Each entry includes the `actor`, the `from`/`to` of the status and, depending on the case, `reason`, `category`, `resolution`, `evidence_url`, `deferred_until`, `review_message` or `comment`. In entries generated by an approval, the `actor` is the **reviewer**. See the full `action` vocabulary in `model.md`. Reading the audit log itself is not possible on this server (needs CLI: the audit-logs endpoint has no tool); comments record most reasons.
