# Reconciliation Howto

How to reconcile action items with the current scan, using the `np_*` tools. There is no orchestrator script here: the agent runs the algorithm below. Creates and closes are writes: they need this connection's token to allow them, and the agent shows the plan and confirms with the user before executing.

## Concept

See `concepts/reconciliation.md` for the background. Summary: every time an agent scans, it must (1) create items for new problems and (2) auto-close items that no longer apply.

## Input format

The current list of problems from the scan, as JSON the user pastes in the conversation (needs CLI: a local file is not readable). Each object needs at least:

1. The field identified by the metadata key (at the root or inside `metadata`)
2. The fields to create the action item: `title`, `priority`, `category_slug` or `category_id`, `metadata`
3. Optional: `description`, `value`, `affected_resources`, `references`, `labels`

```json
[
  {
    "cve_id": "CVE-2024-1234",
    "title": "Critical: lodash CVE-2024-1234",
    "priority": "critical",
    "category_slug": "security-vulnerability",
    "value": 85,
    "description": "## Vulnerability\n...",
    "metadata": {
      "cve_id": "CVE-2024-1234",
      "cvss_score": 8.5,
      "package": "lodash",
      "current_version": "4.17.19",
      "fixed_version": "4.17.21"
    },
    "affected_resources": [
      {"type": "application", "name": "payment-service"}
    ]
  }
]
```

## Parameters

| Parameter | Required | Description |
|------|----------|-------------|
| `nrn` | Yes | NRN scope to reconcile |
| `agent_id` | Yes | `created_by` filter. Only closes items of this agent |
| `metadata_key` | Yes | Metadata field used as unique identity (e.g. `cve_id`, `resource_arn`) |
| problems | Yes | The current problem list (JSON above) |
| dry run | No | Print the plan without executing the creates/closes |

### Permissions and identity

- **Permissions**: the auto-close uses the `close` action, which needs `governance:action_item:close` (plus `:create`, `:list`, `:read` and `:update` to create, list and comment). See `concepts/permissions-matrix.md`.
- **Identity**: the API resolves the actor from the token. On create, `created_by` (set to `agent_id`) is only honored for callers with delegation rights; on auto-close there is no actor override. The `created_by` the created items end up with must match the `agent_id` used to filter on the next run. If the agent's token has **no** delegation, items are attributed to the token identity and the `created_by=<agent_id>` filter will not find them on the next run (and the reconciler would recreate duplicates). In practice: use the token's own identity as `agent_id`, or run with delegation.

## Algorithm

1. Build `currentByKey = {metadata_key_value: problem}` from the problems.
2. Fetch the agent's live items: `np_list {entity: "action_item", filters: {nrn, created_by: <agent_id>, status_not_in: "resolved,rejected,closed", limit: 100}}`, paging with `offset` until `pagination.total` is covered. (The list cannot filter several statuses positively; the live set is everything but the terminal states.)
3. Build `existingByKey = {item.metadata[key]: item}` from the result.
4. Diff:
   - **Create**: keys in `currentByKey` not in `existingByKey` → `np_create {entity: "action_item", body: {nrn, created_by: <agent_id>, ...problem}}` for each.
   - **Close**: keys in `existingByKey` not in `currentByKey`, only when the item's `status` is `open`:
     - `np_create {entity: "action_item/comments", id, body: {content: "Auto-closed: <key>=<value> no longer detected by <agent_id>"}}`
     - `np_create {entity: "action_item/close", id, body: {reason: "Resource no longer present in latest scan; auto-closed by reconciliation"}}`
   - **Unchanged**: in both.
   - **Skipped**: obsolete items in `deferred` or `pending_*` (NOT closed; only reported).
5. Report a summary:

```json
{
  "dry_run": false,
  "scan": {"current_problems": 7, "existing_items": 6},
  "created": 2,
  "closed": 1,
  "unchanged": 5,
  "skipped": 1
}
```

- `created`: new problems without an item → created.
- `closed`: `open` items whose problem is no longer detected → auto-closed.
- `unchanged`: items whose problem is still present.
- `skipped`: obsolete `deferred` / `pending_*` items → respected, only listed.

## Dry run

Do steps 1-4 without writing, and list what **would** happen:

```
WOULD CREATE: CVE-2024-1234 (Critical: lodash...)
WOULD CREATE: CVE-2024-5678 (High: express...)
WOULD CLOSE: ai_old (key cve_id=CVE-2023-9999 no longer detected)
WOULD SKIP: ai_def (status=deferred, respecting human decision)
```

Recommended the first time, to verify the behavior before executing for real. After the user confirms, execute.

## When NOT to use reconciliation

- **Transient problems**: alerts that self-resolve in seconds. Better with a TTL.
- **Non-deterministic detection**: if the scan can fail and "not detected" does not mean "does not exist", do NOT auto-close. Only create new ones.
- **Items shared between agents**: each agent only closes its own (filter by `created_by`).

## End-to-end example

1. Ensure the category (idempotent; see `categories-crud.md`): `{nrn: "organization=1:account=2", name: "Security Vulnerability", color: "#DC2626", icon: "shield", unit_name: "Risk Score", unit_symbol: "R", config: {max_deferral_days: 90}}`.
2. Run the scanner (needs CLI: your own scanner runs outside this server) and hand the problems JSON to the agent.
3. Reconcile as a dry run and show the plan.
4. If it looks right and the user confirms, execute the creates and closes.
