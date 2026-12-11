---
name: np-notification-manager
description: "This skill should be used when the user asks to \"create a notification channel\", \"debug notifications\", \"resend a notification\", \"check channel configuration\", \"inspect notification delivery\", or needs to manage nullplatform notification channels (agent, GitHub Actions, GitLab, http) and test notification delivery. Covers only the notification channels (events routed to agents, CI workflows and webhooks), including the GitHub channel that dispatches a `workflow_dispatch` to run service provisioning without an agent. It does NOT cover Communications (the dashboard bell/inbox, announcements and banners, inbox rules, inbox settings); use `np-communications` for those."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "verify that a channel's cmdline entrypoint/service path exists and is executable on the agent host (local files)"
    - "read agent logs (--command-executor-debug) on the agent host"
    - "GitHub checks with `gh` (repo, branch, workflow file, workflow_dispatch, workflow state, runs and run logs): the user runs them or confirms the values"
    - "read a notification's delivery result on its own (GET /notification/{id}/result): np_read the notification with include_results and take results"
  drop: []
---

# np-notification-manager

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Dedicated skill for managing notification channels and notifications in NullPlatform. Centralizes creation, inspection, and debugging of channels that connect platform events with their executor: an agent, a GitHub Actions workflow, a GitLab pipeline or a webhook.

## Critical Rules

1. **Scope check first.** This skill is about notification channels (the `notification/channel` and `notification` entities). If the user is talking about what people see in the dashboard (the bell, the inbox, announcements and banners, inbox rules, "my inbox settings"), that is Communications (the `communications/…` entities): say so, do not use these commands for it, and use the `np-communications` skill instead (`np_skill_read {name: "np-communications"}`).
2. **Use only the MCP tools** (`np_list`, `np_read`, `np_create`, `np_patch`, …) to reach the API.
3. **Confirm before creating or modifying** channels. Show the complete configuration and ask for explicit confirmation. `np_create`, `np_patch` and `np_delete` go through only if this connection's token allows them.
4. **Ask with options, not plain-text question lists.** Before each batch, look up what the platform already knows (providers, existing channels, specifications) and offer it as options; the user can always answer "Other".
5. **Validate per type before creating.** `agent`: selector tags match a live agent. `github`: the repository, reference and workflow file exist and the workflow accepts `workflow_dispatch` (needs CLI: `gh`, see the github doc; otherwise ask the user to confirm). Never create a channel with an empty filter value.
6. **Stay client-agnostic.** Nothing in these flows assumes a particular organization, GitHub owner, repository layout or workflow name. Every value comes from the user or from what the API returns for their NRN.

## Available Commands

| Command | Description |
|---------|-------------|
| `list` | List active channels for an NRN |
| `create` | Create a notification channel (guided) |
| `inspect <channel-id>` | View detailed configuration of a channel |
| `notifications <nrn>` | View recent notifications for an NRN |
| `resend <notification-id> [channel-id]` | Resend a notification |
| `debug <channel-id>` | Diagnose delivery problems |

---

## Command: List Channels (`list`)

```
np_list {entity: "notification/channel", filters: {nrn: "<account-nrn>"}}
```

The endpoint has no status filter (only `nrn` and `type`): from the result, keep the channels whose `status` is `active`.

Show summary table:

```
| ID        | Description       | Type  | Source           | Selector              | Filters                              |
|-----------|-------------------|-------|------------------|-----------------------|--------------------------------------|
| 12345     | k8s scope         | agent | telemetry,service| cluster:runtime       | spec.slug=$eq:kubernetes-custom      |
| 12346     | postgres service  | agent | service          | cluster:runtime       | spec.slug=$eq:postgres-k8s           |
```

---

## Command: Create Channel (`create`)

Guided flow. Three batches of questions; the second one depends on the channel type.

### Phase 0 — Pre-flight (no questions yet)

Collect what can be offered as defaults:

```
np_list {entity: "account"}                                                       # NRN options
np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}                 # existing channels: reuse their config (keep status active)
np_list {entity: "service_specification", filters: {nrn: "<nrn>"}}                # specs: filter options (no show_descendants here; also try the parent NRNs)
np_list {entity: "provider", filters: {nrn: "<nrn>", specification_slug: "github-configuration", limit: 100}}   # list results carry attributes: null
np_read {entity: "provider", id: "<id>"}                                          # each github-configuration provider: setup.organization, setup.installation_id
np_list {entity: "controlplane/agent", filters: {nrn: "<nrn>"}}                   # agents and their tags (agent type)
```

`gh` is not available here (needs CLI: `gh`). Repository, branch and workflow questions are asked with the values already used by existing github channels as options plus "Other", and the existence checks are skipped with a warning (or the user runs them and reports back).

### Batch 1 — What and where (all types)

1. **NRN** — options from `account` (`organization=<org>:account=<id>`), plus the organization NRN. Namespace-level NRNs via "Other".
2. **Channel type** — `agent`, `github`, `gitlab`, `http`. Mark `agent` `(Recommended)` only when at least one agent is connected for that NRN; mark `github` `(Recommended)` when the NRN already has github channels and no agent.
3. **Purpose / sources** — Scope `["telemetry","service"]`, Service `["service"]`, Telemetry only `["telemetry"]`, Entity hooks `["entity"]`.
4. **Description** — offer a generated default (`<type> channel for <spec or purpose>`) plus "Other". Always set one: channels created by IaC often have an empty description and are hard to tell apart.

### Batch 2 — Type-specific configuration

- `agent` → the agent questions below (unchanged).
- `github` → `np_skill_read {name: "np-notification-manager", path: "docs/github-channel.md"}` (questions, autocompletion sources, validation, JSON).
- `gitlab` / `http` → not guided yet. Build the body from the official docs (`np_docs_search {query: "notification channels"}`) and still run Batch 1, Batch 3 and the confirmation.

#### Agent questions

4. **Command configuration**:
   - Entrypoint path (e.g., `<repo-path>/entrypoint`)
   - Service path argument (e.g., `--service-path=<repo-path>/<scope-dir>`)
   - Overrides path (optional, e.g., `--overrides-path=<path>`)
5. **Agent selector tags**: Key-value pairs that must match the agent's `--tags`. Offer the tag sets of the agents returned by `controlplane/agent` as options.

### Batch 3 — Filters (all types)

1. **Specification** — options from `service_specification` (slug + name, mark the one matching the description if any). "Other" for a spec that does not exist yet.
2. **Filter key** — `service.specification.slug` `(Recommended)`: it lets the spec and the channel be declared together (Terraform, GitOps) and it is what the official `service_definition_agent_association` module emits. Offer `service.specification.id` when the user is wiring a channel by hand onto a spec that already exists and wants it to survive a slug change. Both are accepted by the API. If the channel also carries the `telemetry` source, use the module's shape: `{"$or": [{"service.specification.slug": {"$eq": "<slug>"}}, {"arguments.service_specification.slug": {"$eq": "<slug>"}}]}` — metric notifications carry the spec under `arguments`.
3. **Action scope** — all actions `(Recommended)`, or exclude custom actions (`"type": {"$ne": "custom"}`) when custom actions are handled by another channel.

Never accept an empty filter value (`{"service.specification.slug": ""}`). Depending on how the matcher treats it, the channel either never fires (dead channel) or fires for every service event in the NRN (duplicate executions). Both have been seen in the field as confusing leftovers.

### Channel JSON structure (agent)

```json
{
  "nrn": "<nrn>",
  "description": "<description>",
  "type": "agent",
  "source": ["<sources>"],
  "status": "active",
  "configuration": {
    "command": {
      "type": "exec",
      "data": {
        "cmdline": "<entrypoint-path> --service-path=<scope-path>",
        "environment": {
          "NP_ACTION_CONTEXT": "'${NOTIFICATION_CONTEXT}'"
        }
      }
    },
    "selector": {
      "<tag-key>": "<tag-value>"
    }
  },
  "filters": {
    "service.specification.slug": {
      "$eq": "<slug>"
    }
  }
}
```

The github JSON is in the github doc above.

### Key fields

| Field | Description | Common values |
|-------|-------------|---------------|
| `type` | Channel type | `agent`, `github`, `gitlab`, `http`, `slack` |
| `source` | What events it receives | `["service"]`, `["telemetry"]`, `["telemetry", "service"]`, `["entity"]`, `["approval"]`, `["audit"]` |
| `configuration` | Type-specific block | agent: `command` + `selector`; github: `installation_id`, `account`, `repository`, `reference`, `workflow_id` |
| `configuration.command.data.environment` | Environment variables (agent) | Always include `NP_ACTION_CONTEXT` |
| `configuration.selector` | Target agent tags (agent) | Must match the agent's `--tags` |
| `filters` | Which notifications to match | `service.specification.id` or `.slug`, optional `type` |

### Sources explained

- `"service"`: Receives notifications for scope, service and link actions (create, update, delete, custom)
- `"telemetry"`: Receives requests for logs, metrics, instances, and parameters
- `"entity"`: Entity hooks (application:create, deployment events, …)
- For a complete agent-backed scope, always use both: `["telemetry", "service"]`

### Advanced filters

Available operators in filters:
- `$eq` — exact equality (a bare value is the same as `{"$eq": value}`)
- `$ne` — not equal
- `$in` / `$nin` — one of / none of several values
- `$contains` — contains substring
- `$or` / `$and` — combine conditions

Example with multiple filters:
```json
{
  "filters": {
    "service.specification.slug": { "$eq": "my-scope" },
    "arguments.scope_provider": { "$eq": "<spec-id>" }
  }
}
```

### Create the channel

Run the type's validation (agent: selector matches a live agent; github: see the github doc). Show the complete JSON to the user and ask for confirmation. Then (writes must be enabled on the server):

```
np_create {entity: "notification/channel", body: <channel-json>}
```

From the result, take the created channel `id`, show it, and point the user to **Platform settings > Notifications > Channels** in the dashboard. `np_describe {entity: "notification/channel", include_body_schema: true}` gives the body schema if the call is rejected. For a github channel, finish by printing what the workflow must do with the dispatch (contract section of the github doc) and offer `debug <id>` after the first service action.

To change or deactivate a channel later (confirm first): `np_patch {entity: "notification/channel", id: "<channel-id>", body: {...}}`. To remove one: `np_delete {entity: "notification/channel", id: "<channel-id>"}`.

---

## Command: Inspect Channel (`inspect <channel-id>`)

View the complete configuration of a channel:

```
np_read {entity: "notification/channel", id: "<channel-id>"}
```

Show:
1. **General configuration**: ID, NRN, description, type, status, sources
2. **Command**: cmdline, environment variables
3. **Selector**: Tags the agent must have
4. **Filters**: Which notifications it matches
5. **Timestamps**: created_at, updated_at
6. **Validations** (by type):
   - `agent`: the selector has reasonable tags; the cmdline points to an existing path: needs CLI: local file check on the agent host. Ask the user to confirm it, or skip.
   - `github`: `account`/`repository`/`reference`/`workflow_id` resolve (repo exists, ref exists, workflow file present and declares `workflow_dispatch`): needs CLI: `gh`; ask the user to confirm, or skip. `installation_id` is numeric and, when a `github-configuration` provider exists for the NRN (`np_list {entity: "provider", filters: {nrn, specification_slug: "github-configuration"}}`, then `np_read` each), note whether it matches
   - all: the filter references an existing specification (by id or slug) and no filter value is empty

---

## Command: List Notifications (`notifications <nrn>`)

View recent notifications:

```
np_list {entity: "notification", filters: {nrn: "<nrn>", include_results: true}}
```

The endpoint has no `per_page`; it accepts `nrn`, `show_descendants`, `include_results`, `source` and `status` (`success` | `fail`). Show the most recent 20 from the result.

Show table with:

```
| ID       | Action              | Status    | Created            | Channel Deliveries |
|----------|---------------------|-----------|--------------------|-------------------|
| 12345678 | start-initial       | delivered | 2025-05-17T16:37Z  | 1 success         |
| 12345679 | create-scope        | delivered | 2025-05-17T16:38Z  | 1 success         |
| 12345680 | log:read            | failed    | 2025-05-17T16:39Z  | 0 success         |
```

To view the delivery detail of one notification, read it with its results (`needs CLI: reading a notification's delivery result on its own` — no tool does it yet):

```
np_read {entity: "notification", id: "<notification-id>", filters: {include_results: true}}
```

If the call rejects `include_results` in `params`, retry with the id alone and take `results` from the result; `np_describe {entity: "notification"}` shows how the tool takes query parameters on a read. `include_context` needs a secops role.

---

## Command: Resend Notification (`resend <notification-id> [channel-id]`)

Resends a notification for retesting without needing to recreate resources from the UI. Writes must be enabled on the server; confirm with the user first.

Without specific channel (resends to all matching channels):
```
np_create {entity: "notification/resend", id: "<notification-id>", body: {}}
```

With specific channel:
```
np_create {entity: "notification/resend", id: "<notification-id>", body: {"channels": [{"id": <channel-id>}]}}
```

### When to use resend

- **Debugging**: The script failed and you fixed it, you want to re-execute without recreating the scope/deployment
- **Iterative testing**: You're developing a scope and want to test script changes
- **Validation**: You want to verify that an agent fix resolves the problem

### Finding the notification ID

```
np_list {entity: "notification", filters: {nrn: "<scope-nrn>"}}
```

From the result, take the latest 5 and pick by the `action` field of each notification.

---

## Command: Debug Channel (`debug <channel-id>`)

Complete diagnosis of a channel that is not working.

### Automatic checks

1. **Channel status**: Verify it's `active`
   ```
   np_read {entity: "notification/channel", id: "<channel-id>"}
   ```

2. **Executor reachability** (by type):
   - `agent`: find agents with tags matching the selector
     ```
     np_list {entity: "controlplane/agent", filters: {nrn: "<channel-nrn>", status: "active"}}
     ```
     From the result, keep the agents whose tags include every key/value of the selector and verify at least one exists.
   - `github`: there is no executor to reach from nullplatform. Read the last deliveries (check 4): `{"status":204,...}` in a result means GitHub accepted the dispatch, nothing more. Then the run has to be looked up in GitHub at the dispatch minute (needs CLI: `gh run list`; the user runs it or checks the Actions tab). Three outcomes: no run → GitHub dropped it, resend may help; failed run → fix the workflow, resend only repeats the failure; queued run → the runner is down. Full procedure in the github doc.

3. **Filter validation**: Verify the id or slug in filters corresponds to an existing service specification, and that no filter value is empty
   ```
   np_read {entity: "service_specification", id: "<id>"}
   np_list {entity: "service_specification", filters: {nrn: "<channel-nrn>"}}
   ```
   The list has no `slug` filter: from the result, look for the spec whose `slug` equals the filter's. Use `limit`/`offset` if the list is long. Scope-type specs may need `type: "scope"`.

4. **Recent deliveries**: Review last notifications and their results
   ```
   np_list {entity: "notification", filters: {nrn: "<channel-nrn>", include_results: true}}
   ```
   From the result, take the latest 10 and review each one's delivery `results`.

5. **Command path validation** (`agent`): needs CLI: local file access on the agent host. Ask the user to verify that the entrypoint and service-path exist and that scripts have execute permissions.

   (`github`): the workflow at `reference` must still declare `workflow_dispatch` with a string input (needs CLI: `gh`; the user confirms). Read the service the dispatch was for (`np_read {entity: "service", id: "<service-id>"}`): `updated_at` within seconds of `created_at` means the run never reported back; later means the run started and failed mid-way.

### Diagnosis report

```
Channel Debug Report: <channel-id>
=====================================

Channel Status: [PASS] active
Agent Match:    [PASS] 1 agent(s) with matching tags
Filter Valid:   [PASS] slug "kubernetes-custom" exists (spec ID: 123)
Recent Delivery:[WARN] 2/5 notifications failed in last hour
Command Path:   [SKIP] needs CLI: not checkable from here

Issues Found:
  - 2 failed deliveries: Script error in build_context (line 45)
    Notification IDs: 12345678, 12345679
    → Review agent logs for details (on the agent host)
    → Resend with the `resend` command after the fix
```

For a `github` channel the report replaces the agent lines:

```
Channel Status: [PASS] active
Workflow:       [SKIP] needs CLI: gh, ask the user to confirm <account>/<repository>@<reference> .github/workflows/<workflow_id> (workflow_dispatch, input "context")
Installation:   [WARN] 60640523 differs from the github-configuration provider of this NRN (60640569) — fine if the repo lives in another GitHub org
Filter Valid:   [PASS] service.specification.id <uuid> = <slug>
Recent Delivery:[PASS] 5/5 dispatches accepted (204)
GitHub Runs:    [FAIL] 3/5 dispatches have no run in GitHub at that minute (reported by the user)

Issues Found:
  - 3 dispatches accepted by GitHub but never ran → check Actions enabled, workflow not disabled, App installed on the repo
    → Resend once fixed: resend <notification-id> <channel-id>
```

---

## Reference: Channel Types

| Type | Usage | Configuration |
|------|-------|---------------|
| `agent` | Scopes and services executed by the nullplatform agent in the client's infrastructure | `command.type: "exec"` or `"package-exec"`, `cmdline`, `environment`, `selector` |
| `github` | Services provisioned by a GitHub Actions workflow (`workflow_dispatch`), no agent involved | `installation_id`, `account`, `repository`, `reference`, `workflow_id` → `np_skill_read {name: "np-notification-manager", path: "docs/github-channel.md"}` |
| `gitlab` | Same idea on GitLab CI | `project_id`, `reference` |
| `http` | Webhooks: entity hooks, approvals, audit sinks | `url`, `headers` |
| `slack` | Approval and alert messages | Slack app + channel |

Scopes always use `type: "agent"`. Services can use `agent` or a CI type (`github`/`gitlab`); the choice is the client's, both receive the same notification payload. (The API's `type` filter on channel lists accepts `slack`, `http`, `github`, `gitlab`, `azure`, `agent`.)

## Reference: Notification Lifecycle

```
1. User Action (UI/API) → Service/Scope API
2. API creates Notification (status: pending)
3. Platform matches Notification against active channels:
   - source match (service, telemetry)
   - filter match (slug, custom filters)
4. For each matching channel:
   - agent: finds agents with matching selector tags and sends the command via WebSocket
   - github: POSTs a `workflow_dispatch` to GitHub with the notification JSON as the `context` input
5. The executor (agent command or workflow job) runs `np service-action exec`, which reads `NP_ACTION_CONTEXT` and PATCHes the action status
6. Delivery result recorded in the notification's results (for github: GitHub's HTTP status, typically 204)
7. Notification status updated (delivered/failed) — "delivered" means handed over, not executed
```

## Troubleshooting

| Problem | Probable cause | Diagnosis |
|---------|---------------|-----------|
| Channel doesn't match notifications | Incorrect filters or missing source | Verify slug and sources with `inspect` |
| Notification delivered but script doesn't run | Incorrect cmdline or permissions | Verify path and execute permission (needs CLI: on the agent host; the user runs `chmod +x`) |
| Agent doesn't receive | Tags don't match selector | Compare agent tags (`np_list {entity: "controlplane/agent", ...}`) with channel `selector` |
| Delivery timeout | Script takes too long or hangs | Review agent logs with `--command-executor-debug` (needs CLI: on the agent host) |
| Notification failed | Error in script execution | Read the notification with `include_results` for error details |
| Channel in inactive status | Was deactivated manually or automatically | Reactivate with `np_patch {entity: "notification/channel", id, body: {status: "active"}}` (a write, confirm first) |
| github: delivery `204` but the service stays `pending`/`creating` | GitHub accepted the dispatch and no run executed or reported back | Compare service `created_at` vs `updated_at`; look for the run in GitHub at that minute (needs CLI: `gh`); see github doc |
| github: two runs per action | Two channels match the same event (often one with an empty filter value) | List channels for the NRN and fix or delete the broad one |
| github: `422` on dispatch | The notification payload exceeds GitHub's `workflow_dispatch` input size limit | Trim the specification (large OpenAPI specs in attributes are the usual cause) |
