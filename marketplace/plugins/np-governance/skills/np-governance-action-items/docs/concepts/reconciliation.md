# Reconciliation Pattern

A mature agent does not only create action items: it **reconciles** their state with reality on every scan. Reconciliation is the cycle: detect → create new → close obsolete.

## Concept

```
Each agent run:
  1. Scan and get the CURRENT LIST of problems
  2. List the action items the agent already created (open + deferred + pending_*)
  3. Compare by metadata key (idempotency key)
  4. Decisions:
     - NEW problems without an action item → create
     - Existing problems with an action item → noop (or add a comment if something changed)
     - Action items WITHOUT a current problem → close automatically (with a comment)
```

## Safety rules (CRITICAL)

| Rule | Rationale |
|------|-----------|
| **Only close the agent's own items** | Filter `created_by=agent:my-agent` before auto-closing. Never touch items created by humans or other agents |
| **Respect `deferred` items** | If a human deferred it, do not close even if the problem no longer exists. Optional: add a "no longer detected" comment |
| **Do not touch `pending_*` items** | They are in the human approval flow |
| **Always comment before closing** | Add a comment explaining why it was closed (idempotency key, scan time, agent). Leaves traceability |
| **Do not reopen closed items** | If a problem reappears after being closed, create A NEW action item. Keeps history clean |
| **Frequency tied to the scan** | Reconcile on every agent run, not in a separate job |

## Pseudocode example

```python
def reconcile(nrn, agent_id, current_problems, metadata_match_key):
    # 1. Fetch all live items from this agent (paginated)
    existing = fetch_action_items(
        nrn=nrn,
        created_by=agent_id,
        status=['open', 'deferred', 'pending_deferral', 'pending_verification', 'pending_rejection']
    )
    
    existing_by_key = {item.metadata[metadata_match_key]: item for item in existing}
    current_by_key = {p[metadata_match_key]: p for p in current_problems}
    
    results = {'created': 0, 'closed': 0, 'unchanged': 0, 'skipped': 0}
    
    # 2. Create for new problems
    for key, problem in current_by_key.items():
        if key not in existing_by_key:
            create_action_item(nrn, problem)
            results['created'] += 1
        else:
            results['unchanged'] += 1
    
    # 3. Auto-close obsolete items (only the ones in 'open' status)
    for key, item in existing_by_key.items():
        if key not in current_by_key:
            if item.status == 'open':
                add_comment(item.id, f"Auto-closed: {metadata_match_key}={key} no longer detected by {agent_id}")
                close_action_item(item.id, actor=agent_id,
                                  reason="Resource no longer present in latest scan; auto-closed by reconciliation")
                results['closed'] += 1
            else:
                # deferred / pending_* — respect human decision
                results['skipped'] += 1
    
    return results
```

## How to run it here

There is no orchestrator script. The agent runs the algorithm with the tools, as described step by step in `operations/reconciliation-howto.md`:

- fetch: `np_list {entity: "action_item", filters: {nrn, created_by, status_not_in: "resolved,rejected,closed", limit: 100}}` (with `offset` paging);
- create: `np_create {entity: "action_item", body}`;
- comment: `np_create {entity: "action_item/comments", id, body: {content}}`;
- close: `np_create {entity: "action_item/close", id, body: {reason}}`.

The current problems come from the user as pasted JSON (needs CLI: reading a local file is not possible). Each object holds at least the `metadata-key` field:

```json
[
  {
    "cve_id": "CVE-2024-1234",
    "title": "Critical: lodash CVE-2024-1234",
    "priority": "critical",
    "metadata": {
      "cve_id": "CVE-2024-1234",
      "cvss_score": 8.5,
      "package": "lodash"
    }
  },
  {
    "cve_id": "CVE-2024-5678",
    "title": "High: express CVE-2024-5678",
    "priority": "high",
    "metadata": { ... }
  }
]
```

The summary the agent reports:

```json
{
  "dry_run": false,
  "scan": {
    "current_problems": 7,
    "existing_items": 6
  },
  "created": 2,
  "closed": 1,
  "unchanged": 5,
  "skipped": 1
}
```

`created` = new problems created; `closed` = `open` items auto-closed because their problem is no longer detected; `unchanged` = items whose problem is still present; `skipped` = obsolete `deferred` / `pending_*` items that were respected without touching.

A dry run shows the plan without executing any create or close. Confirm with the user before the real one (creates and closes are writes and need this connection's token to allow them).

## When NOT to use reconciliation

- When the problem is **transient** (e.g. monitoring alerts that self-resolve in seconds). Better handled with a TTL.
- When it is hard to know whether "not detected" means "does not exist" or "the scan failed". Then do NOT auto-close: only create new ones.
- When several agents share the same `metadata.<key>` but a different `created_by`. Each closes only its own.
