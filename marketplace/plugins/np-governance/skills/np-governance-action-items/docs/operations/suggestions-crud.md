# Suggestions CRUD

Suggestions are nested under their action item (entity `action_item/suggestions`). Writes need this connection's token to allow them; confirm with the user first.

Path params: list and create take `id` (the action item id); read, patch and the transition entities take `actionItemId` and `id` (the suggestion id).

## List

`np_list {entity: "action_item/suggestions", params: {id: <ai_id>}}`

The public operation declares no query filters. Narrow from the result: take the suggestions whose `status` is `pending|approved|applied|failed|rejected|expired`, whose `owner` is `<executor_id>`, or whose `created_by` is `<agent_id>`.

## Get

`np_read {entity: "action_item/suggestions", params: {actionItemId: <ai_id>, id: <s_id>}}`

## Create

`np_create {entity: "action_item/suggestions", id: <ai_id>, body: {owner, confidence?, description?, metadata?, user_metadata?, user_metadata_config?, expires_at?}}`

Example body: `{owner: "executor:pr-creator", confidence: 0.95, metadata: {action_type: "..."}, user_metadata: {target_branch: "main"}, user_metadata_config: {target_branch: {label: "...", type: "string"}}, expires_at: "2024-12-31"}`. `expires_at` is a date in the public OpenAPI.

Validations:
- `user_metadata` accepts scalars (string/number/boolean/null) or arrays of scalars. Nested objects give 400 (validated only on the PATCH without `status`; create does not validate it).
- `owner` is required. The creator always comes from the token (`created_by` is only honored for callers with delegation rights).

## Update `user_metadata` / retry

`np_patch {entity: "action_item/suggestions", params: {actionItemId, id}, body}`. The public operation accepts `status: "approved"` (retry a failed one) and `user_metadata`.

`user_metadata` depends on whether the PATCH carries `status`:
- **Without `status`** (field edit): `user_metadata` is **replaced** entirely. Sending `{"key1":"new"}` deletes the other keys; send the whole object to keep them.
- **With `status`** (transition): `user_metadata` is **merged** (only the keys you send change), but `description`, `confidence` and `expires_at` in that request are **ignored**. Edit fields in a separate PATCH without `status`.

## Approve

`np_create {entity: "action_item/suggestions/approve", params: {actionItemId, id}, body: {}}`

Only from `pending` or `failed`. (Same effect as a PATCH with `status: "approved"`.)

## Reject

`np_create {entity: "action_item/suggestions/reject", params: {actionItemId, id}, body: {}}`

Only from `pending`. Terminal.

## Mark applied

`np_create {entity: "action_item/suggestions/applied", params: {actionItemId, id}, body: {execution_result: {success: true, message: "PR #456 created", details: {pr_url: "https://..."}}}}`

Only from `approved`. Terminal. The executor calls it after a successful run.

## Mark failed

`np_create {entity: "action_item/suggestions/failed", params: {actionItemId, id}, body: {execution_result: {success: false, message: "Tests failed", details: {error: "3 tests failed"}}}}`

Only from `approved`. NOT terminal: it can go back to `approved` with the retry.

## Retry

`np_patch {entity: "action_item/suggestions", params: {actionItemId, id}, body: {status: "approved", user_metadata?: {retry_attempt: "2"}}}`

`failed` → `approved`. The optional `user_metadata` adjusts parameters for the retry.

## Find approved suggestions (executor helper)

All `approved` suggestions of one owner:

1. `np_list {entity: "action_item", filters: {nrn, status: "open", limit: 100}}`, paging with `offset` until you have every item.
2. For each item, `np_list {entity: "action_item/suggestions", params: {id: <item id>}}`; from the result, take the suggestions with `status = "approved"` and `owner = <owner>`.
3. Keep each match as an `{action_item, suggestion}` pair.

This is one call per open action item; limit the scope with `nrn` (and `created_by` if you know the detector) to keep it small.

## Poll approved suggestions (one shot)

Same as above. With `include failed`, also keep the suggestions in `failed` that meet the retry policy (default 3 attempts, counted from `execution_result.details.attempt`). The agent does one pass per request; repetition needs a scheduler (needs CLI: a cron or local loop).

## Check hold (executor helper)

Detects human hold/abort instructions in an action item's comments.

1. `np_list {entity: "action_item/comments", params: {id: <action_item_id>}}`.
2. Discard the auto-generated comments: those whose `author` starts with `executor:` or `agent:`. The rest are human comments.
3. From the human comments, find those whose `content` contains (case-insensitive) any of: `abort`, `hold`, `do not execute`, `stop execution`, `cancel execution`, `skip this`, `do not apply`, `no ejecutar`, `detener`, `cancelar ejecucion`. The last one is the hold reason (`<author>: <content>`).
4. Decision: if there is a hold reason, `should_proceed = false` and report the reason plus the human comments (most recent first) as the user instructions; otherwise proceed.

**Important**: every executor must do this **before executing**, to respect human instructions. Read the comments yourself too: a keyword match can be a false positive ("hold" inside "household").
