# Telemetry (Logs and Metrics)

Application logs and metrics. There are two distinct types of logs.

## @endpoint application logs (np_logs)

Gets application logs (container stdout/stderr). Tool:
`np_logs {application_id, scope_id, start_time?, next_page_token?, limit?}`.

### Parameters of `np_logs`
- `application_id` (required), `scope_id` (required; numeric scope id)
- `start_time`: range start, **epoch milliseconds** (default: ten minutes ago)
- `limit`: maximum entries (default 100, max 500)
- `next_page_token`: continuation token from the previous result

`needs CLI`: the original API also took `end_time`, `q` (full-text search), `deploy`
(deployment id), `instance` (pod) and `container`, and `limit` up to 1000. `np_logs` does not
forward them: from the result, filter by text, deployment, pod or container yourself, and page
with `next_page_token` for a longer window.

### Response
```json
{
  "results": [
    {
      "id": "39346312298110922706803320582238329922042752239624716288",
      "message": "{\"level\":30,\"time\":1764349667314,\"msg\":\"Starting server on port: 8080\"}",
      "date": "2025-11-28T17:07:47.511Z"
    }
  ],
  "next_page_token": "..."
}
```

### Example
- Last logs: `np_logs {application_id: "4", scope_id: "5", limit: 100}`
- Containing "error": the same call, then from the result keep the entries whose `message` has "error"
- From a time: `np_logs {application_id: "4", scope_id: "5", start_time: 1764349200000}` (2025-11-28T17:00:00Z)

### Notes
- **Application logs** = container stdout/stderr (application code)
- **Deployment messages** (`np_list deployment` with `include_messages`) = K8s events
- Log aggregates over long windows: `np_lake_query` (`skills/np-lake`) if the lake has the data

---

## @endpoint application metrics (np_metrics)

Gets application metrics. Tool: `np_metrics {application_id, scope_id, start_time?, end_time?}`.

### Parameters of `np_metrics`
- `application_id`, `scope_id` (required)
- `start_time`, `end_time`: ISO 8601 (defaults: last thirty minutes)

It returns the scope's metrics together; an unavailable metric is reported as such instead of
failing. `needs CLI`: the original chose one metric by name and also took `minutes`, `period`
(granularity in seconds, **300+**) and `dimensions`; `np_metrics` sends none of them.

### Available metrics
- `system.cpu_usage_percentage` - CPU usage
- `system.memory_usage_percentage` - Memory usage
- `http.rpm` - HTTP requests per minute
- `http.error_rate` - HTTP error rate
- `http.response_time` - Response time (may require instrumentation)

### Response (shape of each metric in the original)
```json
{
  "application_id": 4,
  "metric": "system.cpu_usage_percentage",
  "start_time": "2025-11-28T16:55:46Z",
  "end_time": "2025-11-28T17:15:46Z",
  "period_in_seconds": 300,
  "results": [{"dimensions": {}, "data": [{"value": 2.52, "timestamp": "2025-11-28T17:14:00.000Z"}]}]
}
```

### Example
`np_metrics {application_id: "4", scope_id: "5", start_time: "2025-11-28T16:00:00Z"}`

### Notes
- Response uses `results[].data[]`, NOT `datapoints[]`
- Dimensions use numeric IDs, NOT slugs (`scope_id:123`, NOT `scope:production`)
- `http.response_time` may return empty if there's no adequate instrumentation
- Metrics for auto-stopped scopes show 0 even though `status` remains `active`
- (Original: `period=60` may cause CloudWatch anomalies; the tool picks its own granularity)

---

## @endpoint scope instances (no tool)

Lists instances/pods of a scope.

`needs CLI: listing the instances (pods) of a scope` — no tool returns them yet. For
the pods of a scope through an agent, `np_create {entity: "controlplane/agent_command", …}` with
`kubectl_get` (`agent-commands.md`) is the closest substitute (a write, confirm first).

### Parameters
- `application_id` (query, required): Application ID
- `scope_id` (query, required): Scope ID

### Response
```json
{
  "results": [
    {
      "instance_id": "main-app-name-scope-name-{scope_id}-d-{deployment_id}{hash}",
      "launch_time": "2026-01-27T08:16:42.000Z",
      "state": "running",
      "spot": false,
      "deployment_id": 123456789,
      "details": {
        "namespace": "nullplatform",
        "ip": "10.x.x.x",
        "dns": "10.x.x.x.nullplatform.pod.cluster.local",
        "cpu": {"requested": 0.2, "limit": 0.8},
        "memory": {"requested": "256Mi", "limit": "384Mi"},
        "architecture": "x86"
      },
      "account": "account-name",
      "account_id": 123,
      "application": "app-name",
      "application_id": 456,
      "namespace": "namespace-name",
      "namespace_id": 789,
      "scope": "scope-name",
      "scope_id": 101112
    }
  ],
  "filters": {"application_id": 456, "scope_id": 101112}
}
```

### Notes
- Returns all running instances/pods for the scope
- `deployment_id` indicates which deployment each instance comes from
- Useful to verify if there are instances from old deployments (stale instances)
- `state` can be: running, pending, terminated
- If there are no instances, returns `results: []`
