# Workflows (Approvals, Notifications, Templates)

Workflow and configuration entities. (The `workflows/*` entities of the workflow engine are in `skills/np-workflow`.)

## @endpoint approval (read)

Gets details of an approval. Tool: `np_read {entity: "approval", id}`.

### Parameters
- `id` (path, required): Approval ID

### Response
- `id`: Approval ID
- `created_at`: Creation timestamp
- `approval_action_id`: Approval action ID (internal reference)
- `entity_id`: ID of the entity requiring approval (e.g., deployment ID as string)
- `aggregator_entity_id`: Aggregator ID (null if not applicable)
- `entity_name`: Entity type (e.g., `deployment`, `service:action`, `scope`)
- `nrn`: Complete resource NRN
- `entity_action`: Action requiring approval (e.g., `deployment:create`)
- `status`: `pending` | `approved` | `auto_approved` | `auto_denied` | `denied` | `cancelled` | `expired`
- `execution_status`: `pending` | `executing` | `success` | `failed` | `expired` - indicates if the approved action has already been executed
- `user_id`: Requesting user ID
- `dimensions`: Context dimensions
  - `environment`: production | staging | development | etc
  - `country`: usa | mx | ar | etc
- `policy_context`: Policy evaluation context
  - `policies[]`: Array of evaluated policies
    - `id`: Policy ID
    - `name`: Descriptive name (e.g., "[SRE] Tests coverage should be above 80%")
    - `selector`: Pre-filter that determines if the policy applies to the request (e.g., by dimensions, entity type)
    - `conditions`: Required conditions. Use MongoDB syntax: `$gte`, `$lte`, `$eq`, `$or`, `$nor`, `$and`
      - Example: `{"build_metadata_coverage_percent": {"$gte": 80}}`
      - Range example: `{"scope.capabilities.memory.memory_in_gb": {"$gte": 2, "$lte": 4}}`
    - `evaluations[]`: Result of each criterion
      - `criteria`: Evaluated criterion
      - `result`: `met` | `not_met`
    - `passed`: boolean - whether the policy passed
    - `selected`: boolean - whether the policy applies to this context (determined by selector)
  - `action`: `auto` | `manual` - whether it was auto-approved or required human intervention
  - `time_to_reply`: Response window (ms). Expires if not answered in time
  - `allowed_time_to_execute`: Post-approval execution window (ms)
- `context`: Complete snapshot of related entities at approval time
  - `user`: Requesting user data
  - `deployment`: Deployment state at approval time
  - `scope`: Target scope data
  - `release`: Release to deploy
  - `build`: Build associated with the release
  - `application`: Application
  - `namespace`, `account`, `organization`: Organizational hierarchy

### Navigation
- **→ deployment**: `entity_id` → `np_read {entity: "deployment", id}` (when `entity_name` is `deployment`)
- **→ user**: `user_id` → `np_read {entity: "user", id}`
- **← deployment NRN**: `np_list {entity: "approval", filters: {nrn: "<deployment nrn>"}}`

### Example
`np_read {entity: "approval", id: "12345"}`

### Supported entity/action combinations

| Entity Name | Entity Action | Description |
|-------------|---------------|-------------|
| `deployment` | `deployment:create` | When creating a deployment |
| `scope` | `scope:create` | When creating a scope |
| `scope` | `scope:recreate` | When recreating a scope |
| `scope` | `scope:write` | When modifying a scope (PATCH) |
| `scope` | `scope:delete` | When deleting a scope |
| `scope` | `scope:stop` | When stopping a scope |
| `service:action` | `service:action:create` | When executing a service action |
| `parameter` | `parameter:read-secrets` | When requesting access to secrets |

### Approval request statuses

| Status | Description |
|--------|-------------|
| `pending` | Waiting for human decision |
| `approved` | Manually approved |
| `auto_approved` | Automatically approved: all policies passed (policy mode), or the checklist run resolved `approve` (checklist mode) |
| `denied` | Manually rejected |
| `auto_denied` | Automatically rejected (policies failed + auto-deny config) |
| `cancelled` | Cancelled by user or system |
| `expired` | Expired without response (exceeded `time_to_reply`) |

### Execution statuses

| Status | Description |
|--------|-------------|
| `pending` | Approved but not started yet |
| `executing` | Execution in progress. An `executing` for more than 60 s (the API measures it from the row's last write, which the approval JSON does not carry: the can-execute check answers `true` for a stale one) has no live executor left: `np_create {entity: "approval/execute", id: "<approval_id>"}` starts it again, or `np_create {entity: "approval/cancel", id: "<approval_id>"}` cancels it (writes: confirm with the user first) |
| `success` | Successfully executed |
| `failed` | Execution failed. `np_create {entity: "approval/execute", id: "<approval_id>"}` retries it, in both modes |
| `expired` | Expired without executing (exceeded `allowed_time_to_execute`) |

### Secret visibility (parameter:read-secrets)

When `entity_action` is `parameter:read-secrets`, the approval controls temporary access
to secret parameter values. Flow:
1. User requests to view secrets from the UI
2. An approval request is created with `entity_action: parameter:read-secrets`
3. If approved, the user gets access for 24 hours
4. The approval expires in 3 days if not answered

### Notes
- `status: approved` + `execution_status: pending` = approved but waiting for deployment to start ("Start deployment" in the UI)
- `status: auto_approved` + `execution_status: pending` = a checklist approval whose specification does not start the action on its own (`definition.execution_trigger: explicit`, the default): it also waits for the Start. `np_list {entity: "approval/checklist", params: {id}}` → `execution.on_approval` says whether a checklist approval starts on its own (`execute`) or waits (`wait`)
- `status: approved` / `auto_approved` + `execution_status: executing` or `success` = approved and deployment already started
- `policy_context.action: manual` indicates policies didn't pass and human approval was required
- `policy_context.action: auto` indicates policies passed and it was auto-approved
- The `context` is an immutable snapshot from the approval moment - useful for auditing
- **Policy operators**: Conditions use MongoDB syntax: `$gte`, `$lte`, `$eq`, `$or`, `$nor`, `$and`
- **Selectors**: Act as pre-filters before evaluating conditions. Determine if the policy applies to the request
- **Scopes**: When `entity_name` is `scope`, the approval is generated when creating a scope that doesn't meet the organization's policies (e.g., memory out of range, incorrect scope_type, scheduled_stop disabled). See `skills/np-developer-actions`, `docs/scopes.md`, Step 5, for querying policies before creating scopes

---

## @endpoint approval (list)

Lists approvals with filters. Tool: `np_list {entity: "approval", filters: {nrn, …}}`.

### Parameters
- `nrn` (query, required): Resource NRN. Supports NRN at different levels:
  - **Application NRN**: returns all app approvals (scopes + deployments)
  - **Deployment NRN**: returns approvals for a specific deployment
  - **Scope NRN**: returns approvals for a specific scope
- also declared: `entity_name`, `entity_action`, `status`, `approval_action_id`, `dimensions`

### Response
```json
{"paging": {"total": 1, "offset": 0, "limit": 30}, "results": [...]}
```

Each result has the same structure as `np_read approval`.

### Example
- Approvals of a deployment: `np_list {entity: "approval", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>:scope=<scope_id>:deployment=<deployment_id>"}}`
- All approvals of an application (scopes and deployments): the same with the NRN cut at `application=<app_id>`

### Notes
- Use the deployment NRN (not just the ID) to filter approvals
- **To discover scope policies**: use the application-level NRN to get previous approvals and take `policy_context.policies[]` with the conditions the organization evaluates
- Listing without NRN may return 403 (unauthorized)
- Returns the same detail level as the individual read, including `policy_context` and `context`

---

## @endpoint approval/execute (create)

Starts the action of an approved approval by sending the callback the entity registered with it
(for a deployment, the call that moves it to `creating`). This is the endpoint behind the
"Start deployment", "Create scope" and "Apply changes" buttons in the UI. It does not approve.

Tool: `np_create {entity: "approval/execute", id: "<approval_id>"}`. It is a write: confirm with the user first; it goes
through only if this connection's token allows it.

### Request
- **Method**: POST, **Body**: `{}` (empty)

### Behavior

First rule that applies (the same rules the can-execute check answers with, see `approval can execute` below):

1. **Already executed** — `execution_status: success`, or `executing` for less than 60 s (the API
   measures it from the row's last write, which the approval JSON does not carry: the can-execute check
   answers `true` for a stale one), on an approval with a registered callback, with or without an
   execution window →
   `200` with the approval as it is: no save, no second callback, no propagation to a group's
   children.
2. **Cannot execute** for any other reason → `400 CANNOT_EXECUTE`: the body reads
   `"The approval request cannot be executed"` (`detail: null`); the reason is not in it:
   the can-execute check's `message` gives it (`Approval is not approved` on a
   `pending`: approve it through its channel first); work it out from the table under
   `approval can execute` below.
3. **Claim.** The row is taken with a compare-and-set (`pending` | `failed` | `executing` older
   than 60 s → `executing`). Exactly one caller wins, so the callback is sent once per approval
   even when two Starts, a pipeline, a reviewer's reply or the policy engine race for it. A caller
   that loses the claim answers `200` with the approval as it is now, without a callback.
4. **Callback**, with a total budget of 10 s: each attempt gets what is left of it, fast errors
   are retried while budget remains, and a timeout is not retried (the call may have landed). The
   approval ends `success` or `failed`; a `failed` is retried with another execute, in both modes.
5. **`deployment_group`**: the group's approval is saved as soon as its callback answers, and its
   children's approvals are updated afterwards, best effort (logged). If that update fails, the
   group keeps its own status (e.g. `success`) and its children stay `approved` + `pending`.

An approval with no registered callback (e.g. `parameter:read-secrets`) has nothing to send: an
execute marks it `success`.

### Response

Returns the approval (same structure as `np_read approval`), with `execution_status` as it
ended: `success` or `failed` after the callback, or unchanged when the call was a no-op.

### Notes
- Empty body (`{}`) - no additional parameters required
- Repeating an execute is safe: once the approval is `success`, or `executing` within the last
  60 s, it answers `200` and sends nothing
- An `executing` older than 60 s means whatever was executing it died mid-callback: an execute
  takes it again and sends the callback again, even if the previous one had landed
- In checklist mode the approval may have started on its own (`definition.execution_trigger`):
  read `execution.on_approval` with `np_list {entity: "approval/checklist", params: {id}}`, or work out the can-execute answer (table below), before
  offering a Start
- **This is the correct path to start an approved deployment** (instead of a direct PATCH to the deployment)
- What the server does have: `np_create {entity: "approval/approve", id, body}` and `approval/deny` (they take a `token`; see `np_describe {entity: "approval/approve", include_body_schema: true}`) — those decide the approval, they do not start the deployment. Writes; confirm with the user.

---

## @endpoint approval can execute (no tool)

Tells whether an execute (`np_create {entity: "approval/execute", id: "<approval_id>"}`) would start the approval's action now.

`needs CLI: asking whether an approval can be executed` — no tool does it yet, so `np_read` /
`np_list` cannot reach it. Work out the answer from the table below with `np_read {entity: "approval", id}`
(`status`, `execution_status`, whether the entity registered a callback).

### Parameters
- `id` (path, required): Approval ID

### Response
- `can_execute`: boolean
- `message`: the reason, first rule that applies:

| `can_execute` | `message` | When |
|---|---|---|
| `false` | `Approval is not approved` / `Approval is expired` | `status` is not `approved` / `auto_approved` |
| `false` | `Approval is already executed` | `execution_status: success`, or `executing` for less than 60 s (the API measures it from the row's last write, which the approval JSON does not carry), on an approval with a registered callback — with or without an execution window |
| `false` | `Approval is expired to execute` | `execution_status: expired` |
| `true` | `Approval is approved and not expired to execute` | `failed`, or `executing` more than 60 s old, on an approval with a registered callback: retryable in both modes |
| `false` | `Approval is not pending to execute` | No execution window and not `pending` (nor retryable, as above) |
| `true` | `Approval is approved and not expired to execute` | Anything else |

An approval with no registered callback (`parameter:read-secrets`) skips the "already executed"
and the retryable rows: its execution window is the access to the secret.

---

## @endpoint notification/channel (read)

Gets details of a notification channel. Tool: `np_read {entity: "notification/channel", id}`.

### Parameters
- `id` (path, required): Channel ID

### Response
- `id`: Numeric ID
- `name`: Channel name
- `type`: slack | email | webhook (agent channels: `agent`, `http`, see `infrastructure.md`)
- `status`: Status
- `nrn`: Context NRN
- `configuration`: Type-specific config

### Example
`np_read {entity: "notification/channel", id: "456"}` (the notifications host is resolved by the server)

---

## @endpoint notification/channel (list)

Lists notification channels. Tool: `np_list {entity: "notification/channel", filters: {nrn, …}}`.

### Parameters
- `nrn` (query, required): Base NRN
- `type` (query): declared by the server
- `showDescendants` (query): **camelCase** - includes channels from lower hierarchy. Not declared by
  the server's catalog for this operation: if it is reported as ignored, list level by level (one NRN per account/namespace) or ask the user for the channel id.
- `limit` (query): Maximum results

### Example
`np_list {entity: "notification/channel", filters: {nrn: "organization=1"}}` (the list takes only `nrn` and `type`: channels of child NRNs are listed per NRN)

### Notes
- Use `showDescendants` (**camelCase**) NOT `show_descendants`
- Inconsistent with `provider` which uses snake_case
- Without `showDescendants` only returns channels at the specified NRN level

---

## @endpoint template (read)

Gets details of an application template. Tool: `np_read {entity: "template", id}`.

### Parameters
- `id` (path, required): Template ID (may be name with version)

### Response
- `id`: Template ID/name
- `name`: Descriptive name
- `version`: Version
- `runtime`: Runtime configuration
- `build_command`: Build command
- `health_check_config`: Health check config
- `resources`: Default resources

### Example
`np_read {entity: "template", id: "react_18.2.0"}`

---

## @endpoint template (list)

Lists available templates. Tool: `np_list {entity: "template", filters: {…}}` (params in `applications.md`).

---

## @endpoint report (list)

Lists available reports (analytics and compliance). Tool: `np_list {entity: "report", filters: {…}}`;
one report: `np_read {entity: "report", id}`. The reports host is resolved by the server. Report
management flows: `skills/np-report`.

---

## @endpoint user (read)

Gets details of a user. Tool: `np_read {entity: "user", id}`.

### Parameters
- `id` (path, required): User ID

### Response
- `id`: Numeric ID
- `email`: User email
- `name`: Name
- `role`: Role
- `status`: Status
- `created_at`, `last_login`: Timestamps

### Common Service Accounts
- `gabriel+scope_workflow_manager_job@nullplatform.io` - Scope lifecycle
- `nullmachineusers+approvals-api@nullplatform.io` - Approvals workflow
- `nullmachineusers+ephemeral-scopes@nullplatform.io` - Auto-stop scheduler

### Example
`np_read {entity: "user", id: "12346"}`

---

## @endpoint user (list)

Lists users. Tool: `np_list {entity: "user", filters: {…}}` (declared: `organization_id`, `email`, `first_name`, `last_name`, `status`, `type`, `id`, `limit`, `offset`).
