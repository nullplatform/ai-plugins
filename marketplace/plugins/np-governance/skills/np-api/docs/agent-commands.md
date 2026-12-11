# Agent Commands

Remote command execution on agents via control plane.

## @endpoint controlplane/agent_command (create)

Executes a command on the agents matched by a selector.

Tool: `np_create {entity: "controlplane/agent_command", body: {…}}`. It is a POST, so it goes through only if this connection's token allows it; the three known commands only read, but confirm
with the user before sending (it runs on the customer's infrastructure).

### Request body
```json
{
  "nrn": "organization=1",
  "selector": {"cluster": "runtime"},
  "command": {
    "type": "exec",
    "data": {
      "cmdline": "nullplatform/scopes/k8s/troubleshooting/dump-status",
      "arguments": ["--deployment-id", "12345", "--k8s-namespace", "nullplatform"]
    }
  }
}
```

### Fields
- `nrn`: required. NRN that owns the agent: the entity's NRN, or `organization=<org_id>` (organization
  from `np_auth_status`). For a deployment or scope dump, take the organization from the `nrn` of
  `np_read {entity: "deployment", id}` / `np_read {entity: "scope", id}` (the part before the first `:`)
- `selector`: matches the `channel_selectors` of agents
  - `cluster`: runtime (K8s agents)
  - `provisioner`: services (Service agents)
  - `service`: a specific service agent (e.g. `my-service`)
  - other organizations use other keys (e.g. `environment`): read the selector from the
    notification channel config, `np_read {entity: "notification/channel", id}`
- `command.type`: `exec`
- `command.data.cmdline`: script/command to execute
- `command.data.arguments`: array of arguments

### Known commands
| Command | Purpose |
|---------|---------|
| `nullplatform/scopes/k8s/troubleshooting/dump-status` | K8s state dump of a deployment (`--deployment-id`) or a scope (`--scope-id`), plus `--k8s-namespace` |
| `nullplatform/scopes/k8s/kubectl_get` | Read-only `kubectl get`. Secret `data`/`stringData` stripped from output |
| `nullplatform/scopes/k8s/kubectl_logs` | Read-only `kubectl logs`. Streaming (`-f`/`--follow`) rejected by the wrapper |

Only `get` and `logs` verbs exist. Do not send other commands.

### Selector → agent channel mapping
```
selector: {cluster: runtime}      →  K8s agents
selector: {provisioner: services} →  Service agents
```

### Examples

Deployment dump (bodies for `np_create`):
```json
{"nrn": "<nrn>", "selector": {"cluster": "runtime"},
 "command": {"type": "exec", "data": {"cmdline": "nullplatform/scopes/k8s/troubleshooting/dump-status",
   "arguments": ["--deployment-id", "<deployment_id>", "--k8s-namespace", "nullplatform"]}}}
```
Scope dump: same with `"arguments": ["--scope-id", "<scope_id>", "--k8s-namespace", "nullplatform"]`.

`kubectl_get` targeted by service selector:
```json
{"nrn": "<nrn>", "selector": {"service": "my-service"},
 "command": {"type": "exec", "data": {"cmdline": "nullplatform/scopes/k8s/kubectl_get",
   "arguments": ["pods", "-n", "nullplatform"]}}}
```

`kubectl_logs`, last 200 lines of the previous container (CrashLoopBackOff triage):
```json
{"nrn": "<nrn>", "selector": {"cluster": "runtime"},
 "command": {"type": "exec", "data": {"cmdline": "nullplatform/scopes/k8s/kubectl_logs",
   "arguments": ["my-pod", "--tail", "200", "--previous"]}}}
```

From the response, take the output from `executions[].results.stdOut`.

### Notes
- Executes directly on the client's K8s infrastructure
- Useful when API info is insufficient
- Requires the agent to be active and reachable: check `np_list {entity: "controlplane/agent", filters: {nrn}}` and its `heartbeat`
- `kubectl` run by the user against their own cluster is `needs CLI: kubectl`
