# Executor Patterns

Patterns for an executor agent that polls approved suggestions, executes them and reports the result. Writes need this connection's token to allow them; confirm with the user first.

## Full flow

```
per tick:
  1. find approved suggestions for this owner
  2. for each (action_item, suggestion):
       a. check hold on action_item.id → if hold, skip
       b. add comment "Execution started..."
       c. execute the action based on suggestion.metadata.action_type
       d. if success:
            - mark suggestion applied (with execution_result)
            - add comment with the result
            - if the action resolves the problem: resolve the action item (resolution + evidence_url)
       e. if failure:
            - mark suggestion failed (with execution_result)
            - add comment with the error
  3. retry failed suggestions (up to N attempts)
```

## Steps with tools

1. **Find approved**: the "Find approved suggestions" procedure in `suggestions-crud.md`.
2. **Hold**: the "Check hold" procedure in `suggestions-crud.md`.
3. **Comment**: `np_create {entity: "action_item/comments", id: "<ai_id>", body: {content: "## Execution started\nProcessing suggestion <s_id> (action_type=<type>)"}}`.
4. **Execute**: depends on `metadata.action_type` (`dependency_upgrade`, `right_sizing`, `config_change`, …). The work itself (a PR, a config change) is outside this server: needs CLI: whatever the action needs (git, a cloud CLI, …). The agent can only report it.
5. **Report**: `np_create {entity: "action_item/suggestions/applied" | "action_item/suggestions/failed", params: {actionItemId, id}, body: {execution_result: {success, message, details}}}`, then a comment as in 3.

The agent does one pass per request. A loop over ticks (cron, event webhook) needs a local scheduler: needs CLI: cron or a local process.

> **Identity**: the API resolves the executor identity from the token. An `author` / `actor` override is only honored for callers with delegation rights; otherwise it is ignored and the token identity is recorded.

## Resolve with evidence

When the executor resolves an action item after a fix, leave a trace of what was done and where:

`np_create {entity: "action_item/resolve", id: "<ai_id>", body: {resolution: "Bumped lodash 4.17.19 → 4.17.21 via PR #456", evidence_url: "https://github.com/org/repo/pull/456"}}`

- `resolution` is persisted as a comment and in the audit log.
- `evidence_url` is recorded in the audit log.

## Approvals in flight (`pending_*`)

`resolve` / `defer` / `reject` may need approval per the **platform approvals service policy** (not the item's `config`). Then the item is not resolved: it goes to `pending_verification` (or `pending_deferral` / `pending_rejection`) and an approval request is created.

The executor **cannot approve or deny** through this API: those endpoints do not exist. It can only poll the status with `np_read {entity: "action_item", id}`:

- **Approved** → the item moves to the final state (`resolved` / `deferred` / `rejected`).
- **Denied or cancelled** → back to `open` with an automatic reviewer comment.

**Recommended**: do not block waiting for the decision. Record that the item is `pending_*`, continue with the others, and on the next tick re-poll and act on the outcome (back to `open`: the fix can be retried; terminal: done).

## Hold/abort detection

The hold check reads human comments and looks for keywords. It is how a human "pauses" an executor in flight: just add a comment like "do not execute, waiting for review".

Why it matters:
- The human approved the suggestion at one point but may have second thoughts.
- It gives a feedback loop between humans and executors without re-rejecting the suggestion.
- It works like a temporary feature flag controlled by comments.

**Recommendation**: check hold BEFORE each potentially irreversible action (creating a PR, changing config, …).

## Retry policy

Failed suggestions can go back to `approved` with the retry patch. Suggested policy:

1. `np_list {entity: "action_item/suggestions", params: {id: "<ai_id>"}}`; from the result take the suggestions with `status = "failed"` and `owner = <owner>`.
2. For each, read `execution_result.details.attempt` (0 if absent).
3. If it is below 3, retry: `np_patch {entity: "action_item/suggestions", params: {actionItemId: "<ai_id>", id: "<s_id>"}, body: {status: "approved", user_metadata: {retry_attempt: "<attempt + 1>"}}}`.

After the retry the suggestion is `approved` again and the executor picks it up on the next poll.

## Error handling

| Error | Mitigation |
|-------|-----------|
| 401/403 | The token lacks `governance:action_item:suggestion:update`. See `permissions-matrix.md` |
| 404 (suggestion not found) | The suggestion was deleted. Skip and continue |
| 400 (invalid status transition / not approved) | Another actor already changed the status (e.g. a human rejected it) or it is not approved. Skip and continue. The API answers **400** for state conflicts, not 409 (409 is only for duplicate slug/name) |
| 5xx | Retry with backoff. Do not mark `failed` for transient API errors |

## Concurrency

If several instances of the same executor run, the same suggestion may be processed twice. Mitigations:

1. **Soft locking via comments**: the first executor to take the suggestion adds `## Claimed by executor:pr-creator-instance-1`. The others check for it before executing.
2. **Internal `executing` status**: if the API supports one (ask the governance team), use it.
3. **External lock** (Redis/etcd) per suggestion id: needs CLI: outside this server.

For most cases **one executor instance per owner is enough** and avoids the problem.

## Frequency

Executors usually run on:
- **Cron** (every 5–15 min) for non-critical cases
- **Event-driven** (webhook from nullplatform when a suggestion becomes approved) for low latency
- **Manual** (a user asks the agent) for troubleshooting

The skill does not impose a frequency; it is the agent's decision.
