# Idempotency Pattern

**Golden rule**: before creating an action item, **always** search by a `metadata.<key>` that uniquely identifies the problem. This avoids duplicates when the agent runs several times.

## Basic pattern

1. Search by metadata key among the live states:
   `np_list {entity: "action_item", filters: {nrn: "organization=1", status_not_in: "resolved,rejected,closed", limit: 100}}`
   The list cannot filter on `metadata.*`: from the result, take the items whose `metadata.cve_id` equals `CVE-2024-1234` exactly, paging with `offset` until `pagination.total` is covered.
2. None found → confirm with the user, then create (needs this connection's token to allow it):
   `np_create {entity: "action_item", body: {nrn: "organization=1", title: "CVE-2024-1234 in lodash", category_slug: "security-vulnerability", created_by: "agent:vuln-scanner", metadata: {cve_id: "CVE-2024-1234", cvss_score: 8.5, package: "lodash"}}}`
3. Already exists → noop, or add a comment with the new info: `np_create {entity: "action_item/comments", id: "<existing id>", body: {content: "..."}}`.

## States to consider when searching

| Scenario | Agent decision |
|----------|----------------|
| No action item exists | **Create new** |
| Exists in `open` | **Do not create**. Optional: add a comment with new info |
| Exists in `deferred` | **Do not create** (a human deferred it on purpose) |
| Exists in `pending_deferral`/`pending_rejection`/`pending_verification` | **Do not create** (in the approval flow) |
| Exists in `rejected` | **Do not create** (a human rejected it) |
| Exists in `resolved`/`closed` | Evaluate: if the problem reappeared after being resolved, create a NEW one (do not reopen the old one, to keep history clean) |

The search above covers the "live" states (`open`, `deferred`, `pending_*`) by excluding the terminal ones with `status_not_in`. To also see the terminal ones, drop `status_not_in`.

## Designing the `metadata` field

`metadata` must contain at least ONE field that uniquely identifies the problem:

| Agent type | Idempotency key | Example value |
|------------|-----------------|---------------|
| Vulnerability scanner | `cve_id` or `vuln_id` | `CVE-2024-1234` |
| Cost optimizer | `resource_arn` or `instance_id` | `arn:aws:ec2:...:i-0abc` |
| Performance analyzer | `endpoint` or `trace_id` | `GET /api/users` |
| Compliance | `rule_id` | `pci-dss-3.2.1` |
| Deprecation tracker | `dep_id` | `python-2.7` |

Besides the idempotency key, it is recommended to include:
- `agent_type`: type of the agent (e.g. `vulnerability-scanner`)
- `agent_version`: version of the agent
- `detected_at`: detection timestamp
- `scan_id`: id of the scan that originated the detection
- Contextual data of the problem (severity, confidence, etc.)

```json
{
  "metadata": {
    "cve_id": "CVE-2024-1234",
    "agent_type": "vulnerability-scanner",
    "agent_version": "1.2.0",
    "detected_at": "2024-01-15T10:30:00Z",
    "scan_id": "scan-abc123",
    "cvss_score": 8.5,
    "severity": "critical",
    "affected_package": "lodash",
    "current_version": "4.17.19",
    "fixed_version": "4.17.21"
  }
}
```

## Supported query filters

The backend applies JSONB filters on `metadata.*` **for string values**. Query string values always arrive as strings and JSONB comparison is type-sensitive, so non-string values (numbers, booleans) do NOT match by query string: a stored `cve_count: 5` does not match `metadata.cve_count=5`. That is why the idempotency key should be a string (`cve_id`, `resource_arn`, etc.). (Verified 2026-07-02 against PostgreSQL.)

On this server, `np_list` only forwards the query parameters the public operation declares (`nrn`, `status`, `status_not_in`, `category_id`, `priority`, `created_by`, `assignee_id`, `assigned`, `due_date_before`, `due_date_after`, `min_value`, `max_value`, `sort`, `order`, `limit`, `offset`); it ignores `metadata.<key>` and `labels.<key>` and says so. Do the exact-match on `metadata` yourself on the result. Also note `pagination.total` is computed without any metadata filter, so count matches from the results, not from `total`.

Other useful filters:
- `created_by=agent:vuln-scanner`: only the agent's items
- `category_id=...`: the only real category filter (`category_slug` in the query string is ignored; resolve the slug to an id first with `np_list {entity: "action_item_category", filters: {nrn}}`)
- `priority=critical`
- `due_date_before=...` / `due_date_after=...`
- `min_value=...` / `max_value=...`

## Error handling

| HTTP code | Probable cause | Action |
|-----------|---------------|--------|
| 409 Conflict | Duplicate slug or another DB uniqueness constraint | Search by metadata and reuse the existing one |
| 400 Bad Request | Validation failed (invalid NRN, missing fields) | Log and skip; review the payload |
| 401/403 | Token lacks `governance:action_item:create` | See `permissions-matrix.md` |
| 404 | Category does not exist | Run the ensure-category procedure first (`categories-crud.md`) |
