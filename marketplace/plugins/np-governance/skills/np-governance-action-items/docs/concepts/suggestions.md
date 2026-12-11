# Suggestions

A **suggestion** is an automated proposal to fix an action item. It has its own lifecycle and is processed by an **executor agent** distinct from the **detector agent** that created it.

## Roles

| Role | Description | Example identifier |
|------|-------------|--------------------|
| **Detector agent** | Creates the action item and the suggestion. Reported as `created_by` | `agent:vulnerability-scanner` |
| **Human / System** | Approves or rejects the suggestion (dashboard or API) | human user |
| **Executor agent** | Finds approved suggestions, executes them and reports the result. Reported as `owner` | `executor:pr-creator` |

The same agent can act as detector + executor, but **conceptually** they are distinct roles.

## Lifecycle

```
                ┌──────────────────────────────────────────────────────┐
                │  DETECTOR        HUMAN/SYSTEM       EXECUTOR         │
                │  creates         approves           executes         │
                │                  or rejects         and reports      │
                │                                                      │
  ┌─────────┐  │  ┌──────────┐                       ┌─────────┐      │
  │ pending │──┼─►│ approved │──────────────────────►│ applied │ TERM │
  └────┬────┘  │  └────┬─────┘                       └─────────┘      │
       │       │       │                                              │
       │       │       │                              ┌─────────┐     │
       │       │       └─────────────────────────────►│ failed  │     │
       │       │                                      └────┬────┘     │
       │       │                                           │          │
       │       │                            retry          │          │
       │       │                          ┌────────────────┘          │
       │       │                          v                           │
       │       │                     ┌──────────┐                     │
       │       │                     │ approved │                     │
       │       │                     └──────────┘                     │
       │       │                                                      │
       ├───────┼─► rejected   TERM (rejected by human)                 │
       │       │                                                      │
       └───────┼─► expired    TERM (expired without action)            │
                │                                                      │
                └──────────────────────────────────────────────────────┘
```

### Terminal states

`applied`, `rejected`, `expired`: they cannot change.

### Retryable state

`failed`: can go back to `approved` to retry.

### Transitions

Each transition has its own action entity, called with `np_create` and `params: {actionItemId, id}` (the retry is an `np_patch`). Writes need this connection's token to allow them; confirm with the user first.

| From → To | Call |
|-----------|------|
| pending → approved | `np_create {entity: "action_item/suggestions/approve", params, body: {}}` |
| pending → rejected | `np_create {entity: "action_item/suggestions/reject", params, body: {}}` |
| approved → applied | `np_create {entity: "action_item/suggestions/applied", params, body: {execution_result: {...}}}` |
| approved → failed | `np_create {entity: "action_item/suggestions/failed", params, body: {execution_result: {...}}}` |
| failed → approved (retry) | `np_patch {entity: "action_item/suggestions", params, body: {status: "approved"}}` |

(Upstream expresses all of them as a patch of the suggestion with `{status: "..."}`; the public API also exposes the dedicated action entities above, which are what this server reaches for approve, reject, applied and failed.)

## Auto-generated comments

Every suggestion status change **automatically** generates a comment on the parent action item. The comment includes the actor (who made the change) and the transition. Agents do not need to add comments for those events, though they may add extra comments with progress details.

## `metadata` vs `user_metadata` vs `user_metadata_config`

Three JSON fields with distinct purposes. See `metadata-vs-user-metadata.md` for detail.

**Summary**:
- `metadata` → technical data for the executor (free-form, nested, not editable by the user)
- `user_metadata` → user-editable params (flat, scalars only, editable only in pending/failed)
- `user_metadata_config` → descriptive schema of each `user_metadata` key so the UI renders forms

## Operations

| Operation | Call | Permission |
|-----------|------|------------|
| List the suggestions of an action item | `np_list {entity: "action_item/suggestions", params: {id}}` | `governance:action_item:read` |
| Read one suggestion | `np_read {entity: "action_item/suggestions", params: {actionItemId, id}}` | `governance:action_item:read` |
| Create a suggestion | `np_create {entity: "action_item/suggestions", id, body}` | `governance:action_item:suggestion:create` |
| Update a suggestion | `np_patch {entity: "action_item/suggestions", params: {actionItemId, id}, body}` | `governance:action_item:suggestion:update` |
| Delete a suggestion | `needs CLI: deleting a suggestion` — no tool does it yet | `governance:action_item:suggestion:delete` |

## Reading and filtering

`np_list {entity: "action_item/suggestions", params: {id: "<action_item_id>"}}` and `np_read {entity: "action_item/suggestions", params: {actionItemId, id}}`.

The public list operation declares no query filters. To filter by `status` (`pending`, `approved`, `applied`, …), `owner` (executor identifier) or `created_by` (detector agent), take the matching suggestions from the result.

## Expiry

If a suggestion has `expires_at` and nobody acted before that date, the system moves it to `expired` (terminal). Approving an expired one fails.

## Confidence

Optional `confidence` field (0.0–1.0) indicates the detector's certainty. Level convention in `confidence-levels.md`.

## Pattern: detector + executor flow

**Detector**
1. Create the action item with an identifying metadata (after the idempotency search):
   `np_create {entity: "action_item", body: {nrn: "organization=1", title: "...", category_slug: "security-vulnerability", created_by: "agent:vuln-scanner", metadata: {cve_id: "CVE-2024-1234"}}}`. Take `id` from the result.
2. Create the suggestion with metadata for the executor:
   `np_create {entity: "action_item/suggestions", id: "<ai_id>", body: {owner: "executor:pr-creator", confidence: 0.95, metadata: {action_type: "dependency_upgrade", package: "lodash", to_version: "4.17.21"}, user_metadata: {target_branch: "main", auto_merge: "false"}}}`. Take `id` from the result (the suggestion id).

**Human approves**
`np_create {entity: "action_item/suggestions/approve", params: {actionItemId: "<ai_id>", id: "<s_id>"}, body: {}}`

**Executor**
1. Poll for approved suggestions of the owner (procedure in `operations/suggestions-crud.md`).
2. Before executing, check hold/abort in human comments (same document). If there is a hold, stop and report the reason.
3. Execute (executor-specific logic; needs CLI for whatever the action does) and report:
   `np_create {entity: "action_item/suggestions/applied", params: {actionItemId: "<ai_id>", id: "<s_id>"}, body: {execution_result: {success: true, message: "PR #456 created", details: {pr_url: "https://..."}}}}`
