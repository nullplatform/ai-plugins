# Deployments

Deployments are instances of releases deployed to scopes. They include K8s event messages.

## @endpoint deployment (read)

Gets details of a deployment. Tool: `np_read {entity: "deployment", id}`.

### Parameters
- `id` (path, required): Deployment ID
- `include_messages` (query, **recommended**): Includes error messages. Default: false.
  `np_read {entity: "deployment", id, filters: {include_messages: true}}`.

### Response
- `id`: Numeric ID
- `status`: Possible states:
  - **In progress**: `pending` | `provisioning` | `deploying` | `running` | `finalizing`
  - **Finished**: `finalized` | `rolled_back` | `cancelled` | `failed`
- `scope_id`: Scope ID
- `application_id`: Application ID
- `release_id`: Deployed release ID
- `build_id`: Build ID (may be null in deployments without a build)
- `deployment_group_id`: Group ID if part of a multi-scope deploy
- `specification.replicas`: Number of replicas
- `specification.resources`: memory, cpu
- `status_started_at`: Timestamps for each phase (provisioning, deploying, finalized, rolled_back)
- `messages[]`: Array of events (only with `include_messages`)
  - `level`: INFO | ERROR | WARNING
  - `message`: Event text
  - `timestamp`: Epoch milliseconds

### Navigation
- **→ scope**: `scope_id` → `np_read {entity: "scope", id}`
- **→ application**: `application_id` → `np_read {entity: "application", id}`
- **→ release**: `release_id` → `np_read {entity: "release", id}`
- **→ build**: `build_id` → `np_read {entity: "build", id}`
- **→ deployment actions**: `scope_id` → scope → `instance_id` → `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}}`
- **← scope**: `np_list {entity: "deployment", filters: {scope_id}}`

### Example
`np_list {entity: "deployment", filters: {scope_id: "<scope_id>", include_messages: true}}`, then take deployment `12345`.

### Notes
- **ALWAYS get `include_messages`** for troubleshooting
- Without it, the messages array comes empty or minimal
- Timestamps in messages are epoch milliseconds (divide by 1000)
- BackOff events = container crashes (critical indicator)
- `status: finalized` does NOT mean success - review messages for errors
- The actual deployment errors are in the actions of `scope.instance_id` (`service/action`), not in the deployment
- Old deployments (>30 days) may have truncated messages: `np_lake_query` over the deployment history (`skills/np-lake`) is the fallback

---

## @endpoint deployment (list)

Lists deployments. Tool: `np_list {entity: "deployment", filters: {…}}`.

### Parameters
Declared by the server: `scope_id` (up to 10 comma-separated), `application_id` (one value),
`include_messages`, `limit` (default 30), `offset`. The original also used `status`,
`sort` (e.g. `created_at:desc`) and `deployment_group_id`: these are not declared, so they are ignored and
reported back. From the result, filter by `status` and `deployment_group_id` and order by `created_at` yourself.

### Response
```json
{"paging": {"total": 150, "offset": 0, "limit": 30}, "results": [...]}
```

### Example
- `np_list {entity: "deployment", filters: {scope_id: "<scope_id>", limit: 50}}`
- Failed ones of an application: `np_list {entity: "deployment", filters: {application_id: "<app_id>", limit: 50}}`, keep `status: failed`
- Most recent first (to find in-progress ones): `np_list {entity: "deployment", filters: {scope_id: "<scope_id>", limit: 20}}`, order by `created_at` descending. If `paging.total` exceeds the page, use `offset` to reach the newest, or `np_lake_query`.

### Notes
- In-progress deployments (`running`, `deploying`, etc.) are the most recent ones
- To verify stale instances, compare instance `deployment_id` vs the scope's `active_deployment` (instances: `needs CLI`, see `telemetry.md`)

---

## @endpoint deployment_group (read)

Gets details of a deployment group (multi-scope deploys). Tool:
`np_read {entity: "deployment_group", id}`; list by application: `np_list {entity: "deployment_group", filters: {application_id}}`.

### Parameters
- `id` (path in the server's catalog): Group ID. The original documented `id` and `application_id`
  as **query** params of the list, not a path param; the catalog has the read by `id`.
  If `np_read` fails, use the list with `application_id` and take the group by `id`.
- `application_id` (query): Application ID

### Response
- `id`: Group ID
- `status`: PENDING | RUNNING | FINALIZING | FINALIZED | FAILED | CANCELED | CREATING_APPROVAL_DENIED
- `application_id`: Application ID
- `release_id`: Release ID
- `deployments_amount`: Number of deployments in the group

### Navigation
- **→ deployments**: `np_list {entity: "deployment", filters: {application_id}}`, keep those with `deployment_group_id` = the group id (that filter is not declared)
