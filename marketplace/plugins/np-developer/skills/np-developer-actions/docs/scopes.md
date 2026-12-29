# Scopes

Write actions for scopes (deployment environments/targets).

Writes (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user first.

Note on reads: `np_read` takes no query params, so `?include_messages=true` is not reachable through it. Use `np_list` with `include_messages: true` and filters that narrow to the entity (e.g. `np_list {entity: "scope", filters: {application_id, include_messages: true}}`), then take the scope you want.

## @action Create a scope

Creates a new scope in an application.

### Mandatory creation flow

**IMPORTANT**: creating a scope needs prior discovery. Do NOT assume values. Follow these steps in order:

> Discovery (steps 1-5) uses `np_lake_query` / `np_list` / `np_read`. The write (step 8) uses `np_create`.

> **Tip:** steps 2-5 of discovery (scope_types, capabilities, dimensions, approvals, existing scopes) are **independent** once you have the application NRN from step 1. Issue them **in parallel**.

#### Step 0: Resolve app_id by name (lake)

If the user gives an application name instead of an id:

```sql
SELECT app_id, app_name, application_slug, status, nrn
FROM core_entities_application FINAL
WHERE _deleted = 0 AND app_name ILIKE {term:String}
LIMIT 10
```

Run with `np_lake_query {sql, params: {term: "%text%"}}`. If the lake is unavailable, the user must give the app_id.

#### Step 1: Application data

`np_read {entity: "application", id: "<app_id>"}`

From the NRN take `organization_id`, `account_id`, `namespace_id` and `application_id`. The application's full NRN is used in the next steps.

NRN format: `organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>`

#### Step 1b: Existing scopes (lake)

Before creating, check that no similar scope exists (avoid duplicates):

```sql
SELECT id, name, scope_slug, type, status, provider, tier
FROM core_entities_scope FINAL
WHERE _deleted = 0 AND application_id = {app_id:UInt64}
ORDER BY name
```

Show the user the existing scopes before proceeding.

#### Step 2: Discover available scope types (scope_type)

Scope types are NOT fixed. Each organization/account can have different types. Discover them with the application NRN:

`np_list {entity: "scope_type", filters: {nrn: "<app_nrn>", status: "active", include: "capabilities,wildcard,available"}}`

**Show the user ALL types with `status: active`**, regardless of the `available` field. `available` is informational only (whether the provider is pre-configured) and does **NOT block** scope creation. The nullplatform UI shows every active type as selectable, including `available: false` ones.

Key fields of each scope_type:

| Field | Description |
|-------|-------------|
| `id` | Numeric type id |
| `type` | Type for the create: `web_pool`, `web_pool_k8s`, `serverless`, `custom` |
| `name` | Friendly name (e.g. "Server instances", "Kubernetes", "Serverless", "Scheduled Task") |
| `description` | Type description |
| `provider_type` | `null_native` or `service` |
| `provider_id` | Provider id for the create (e.g. `"web_pool_k8s"` or a UUID) |
| `available` | Boolean, informational only, does NOT block creation. The UI shows all types |
| `parameters.schema` | Capabilities schema (only for `custom` type) |

Example result:

| Name | Type | Provider ID | Available |
|------|------|-------------|-----------|
| Server instances | web_pool | web_pool | false |
| Kubernetes | web_pool_k8s | web_pool_k8s | true |
| Serverless | serverless | serverless | false |
| Scheduled Task | custom | `<uuid>` | true |

**Ask the user which scope type to create, showing ALL active types.** `available` does not restrict the choice.

#### Step 3: Available capabilities

Capabilities define what can be configured in the scope.

**For native types** (`web_pool_k8s`, `serverless`, `web_pool`): the API lists the scope capabilities an application can configure, but `needs CLI: listing the scope capabilities an application can configure` — no tool does it yet. Get the structure of each capability from an existing scope in the same account (`np_list {entity: "scope", filters: {application_id: "<other_app_id>"}}` → its `capabilities`, keyed by slug) and from `np_describe {entity: "scope", include_body_schema: true}`; the table below has the common slugs. Each capability has:
- `slug`: identifier used as the key in the create (e.g. `auto_scaling`, `health_check`, `visibility`)
- `name`: friendly name
- `definition`: JSON schema of the value structure

Common capabilities for Kubernetes:

| Slug | Name | Description |
|------|------|-------------|
| `visibility` | Visibility | public/private (only at creation, cannot be changed) |
| `listener_protocol` | Listener Protocol | Protocol: http/grpc |
| `memory` | Memory | Memory in GB |
| `kubernetes_processor` | Kubernetes Processor | CPU in millicores |
| `auto_scaling` | Auto Scaling | HPA config (instances, CPU, memory) |
| `health_check` | Health Check | Probe config |
| `logs` | Logs | Log provider and throttling |
| `metrics` | Metrics | Metrics providers |
| `continuous_delivery` | Continuous Delivery | Automatic deploy from branches |
| `scheduled_stop` | Scheduled Stop | Auto-stop after inactivity |

**For `custom` types** (like Scheduled Task): the schema comes inline in `scope_type.parameters.schema` from step 2.

#### Step 4: Available dimensions

`np_list {entity: "dimension", filters: {nrn: "<app_nrn>"}}` (use the application's full NRN)

Each dimension has `values` with the valid options. Example:

| Dimension | Available values |
|-----------|------------------|
| Environment | development, staging, production |
| Country | argentina, mexico, us |

#### Step 5: Policies and historical approvals

**IMPORTANT**: before building the questionnaire, read the application's historical approvals to discover which policies apply. This lets you preconfigure the scope to meet ALL the policies and avoid `pending_approval` (which needs manual approval).

`np_list {entity: "approval", filters: {nrn: "<app_nrn>"}}`

If there are previous approvals, each has `policy_context.policies[]` with the conditions the organization evaluates. Take:

- `name`: policy name (e.g. "[FinOps] Memory 2-4 GB")
- `conditions`: rules (e.g. `{"memory_in_gb": {"gte": 2, "lte": 4}}`)
- `evaluations[].result`: `met` or `not_met`
- `passed`: boolean, whether the policy passed
- `dimensions`: from the approval, to know which environment each policy applies to

**Use this to:**

1. **Preconfigure capabilities**: adjust defaults to meet the policies
   - E.g. if a policy requires `memory_in_gb >= 2`, use 2 GB minimum instead of 1 GB
   - E.g. if a policy requires `scheduled_stop.enabled = true`, enable scheduled_stop
2. **Pick the right scope_type**: if a policy requires a specific type (e.g. `web_pool` for stress-test), use it directly: `available` doesn't block creation

**Preferred method: approval dry-run** (validates policies without creating the scope):

`np_create {entity: "approval/dry-run", body: {...}}`. It is a validation, it creates nothing, but it is a create call: it needs this connection's token to allow it.

```json
{
  "nrn": "<app_nrn>",
  "action": "scope:create",
  "dimensions": {"environment": "stress-test", "country": "uruguay"},
  "requested": {
    "type": "web_pool",
    "dimensions": {"environment": "stress-test", "country": "uruguay"},
    "application_id": <app_id>,
    "capabilities": {
      "memory": {"memory_in_gb": 1},
      "scheduled_stop": {"timer": "3600", "enabled": true}
    }
  }
}
```

The response says:
- `action: "approve"` → all policies pass, the scope will be auto-approved
- `action: "manual"` → some policy failed, manual approval will be required

Each evaluated policy includes `name`, `conditions`, `evaluations[].result` (`met`/`not_met`) and `passed`. `conditions` use dot notation: `scope.type`, `scope.capabilities.memory.memory_in_gb`, etc.

**IMPORTANT**: `requested` uses the **same structure** as the scope create body. Trying dry-run before creating lets you adjust the configuration until `action` is `"approve"`.

See `@action Dry-run a scope against the policies` below for the full documentation.

#### Step 5b: (Optional) Existing scopes as reference

`np_list {entity: "scope", filters: {application_id: "<app_id>"}}`

Use it to:
- See which scopes exist (the name must be unique)
- Use an existing scope as a configuration reference
- See the real capabilities structure (useful to understand the format)

#### Step 6: Build the questionnaire

Based on the scope_types, capabilities and the **policies discovered (step 5)**, build questions for the user. Use the policies to preselect values that meet the requirements.

**First round of questions** (always):
1. **Scope type**: options from step 2 (all active ones). If a policy requires a specific type, tell the user
2. **Dimensions**: options from step 4 (e.g. environment=production, country=argentina)
3. **Memory**: based on the `memory` capability (GB options). **Respect policy ranges** (e.g. if the policy requires 2-4 GB for production, the default must be 2 GB, not 1 GB)

**Second round** (depends on the chosen type):

For **Kubernetes** (web_pool_k8s):
4. **Visibility**: public/private (`visibility` capability). NOTE: chosen only at creation, cannot be changed later
5. **Protocol**: http/grpc (`listener_protocol` capability)
6. **Scaling**: fixed or auto (`auto_scaling` capability). If auto → ask min/max replicas
7. **Advanced options** (multi-select): custom health check, Continuous Delivery, Scheduled Stop

For **Scheduled Task** (custom):
4. **Cron expression**: execution frequency
5. **Concurrency policy**: Allow, Forbid, Replace
6. **Retries**: number of retries (default 6)
7. **History limit**: past executions to keep (default 3)
8. **Continuous Delivery**: enable or not

#### Step 7: Confirm with the user

Show a friendly summary. Do NOT show technical details (tool, JSON). The user only needs to understand what will happen.

Example:

> I'll create the scope **Production** with:
>
> - **Type**: Kubernetes
> - **Environment**: production
> - **Country**: argentina
> - **Memory**: 1 GB
> - **Visibility**: Public (Internet)
> - **Protocol**: HTTP
> - **Scaling**: Fixed, 1 instance
> - **Health check**: /health (HTTP)
>
> Confirm?

Ask for explicit confirmation.

#### Step 8: Execute

`np_create {entity: "scope", body: {...}}`

#### Step 9: Verify after creation

**IMPORTANT**: after creating the scope, ALWAYS verify it didn't fail. The scope is created in `pending` or `pending_approval` and can go to `failed`.

1. Wait ~10 seconds and check the scope status: `np_read {entity: "scope", id: "<scope_id>"}`

If the status is `failed`:

2. Take the scope's `instance_id` and read the associated service's actions: `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {limit: 10}}`
3. For each action with `status=failed`, get the messages: `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {id: "<action_id>", include_messages: true}}`

**Common errors and how to fix them:**

| Error in messages | Cause | Solution |
|---|---|---|
| "Failed to deliver notification X to channel Y" + "You're not authorized" | The notification channel's api_key lacks permissions | Check/regenerate the channel's api_key (`np_read {entity: "notification/channel", id: "<channel_id>"}`) |
| "Failed to deliver notification X to channel Y" (no auth detail) | The agent isn't running or the channel doesn't match | Check the agent is active (`np_list {entity: "controlplane/agent", filters: {...}}`) and that the channel has `source: ["entity", "service"]` |
| Timeout or no messages | The agent got the notification but failed to run | Check the agent logs in the cluster (needs CLI: kubectl against the cluster; ask the user) |
| Stays in `pending`/`creating` with no error | `before` entity hook blocking | Entity hooks for the scope NRN with `entity_name=scope`: look for `status: pending/failed`. `needs CLI: listing the entity hook instances of an NRN` — no tool does it yet: only `np_read {entity: "entity_hook", id}` if the id is known; otherwise the UI |

**Full diagnostic flow:**

Scope → `instance_id` → service actions → messages, as in steps 2-3. If the error mentions a notification channel: `np_read {entity: "notification/channel", id: "<channel_id>"}` (check source, filters, api_key, selector). Check the agent is active: `np_list {entity: "controlplane/agent", filters: {organization_id: "<org_id>", account_id: "<account_id>"}}` (look at `status`, `last_heartbeat`).

#### Step 9b: Handle approvals

> **Lake**: pending approvals:
> ```sql
> SELECT id, status, execution_status, created_at
> FROM approvals_approval_request FINAL
> WHERE _deleted = 0 AND status = 'pending'
> AND nrn LIKE {app_pattern:String}
> ORDER BY created_at DESC LIMIT 10
> ```

If the scope falls into `pending_approval` or any approval state:

1. Find the approval for the scope: `np_list {entity: "approval", filters: {nrn: "<scope_nrn>"}}`
2. Approval detail (includes evaluated policies): `np_read {entity: "approval", id: "<approval_id>"}`

**Interpret the approval state:**

| `status` | `execution_status` | Meaning | What to do |
|----------|-------------------|---------|------------|
| `pending` | `pending` | Waiting for human approval | Tell where to approve; mention expiry if there is `time_to_reply` |
| `approved` | `pending` | Approved, not executed | Start it: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `approved` | `executing` | Running | Wait. If it stays `executing`, the question is whether it can be executed again (`needs CLI: asking whether an approval can be executed` — no tool does it yet: read `execution_status` and its age from the approval instead): `can_execute: true` means whatever was running it died (over 60 s): retry with `np_create {entity: "approval/execute", id: "<approval_id>"}` or cancel with `np_create {entity: "approval/cancel", id: "<approval_id>"}`, after confirming with the user; `false` + `Approval is already executed` means it is still running |
| `approved` | `success` | Done | Continue flow |
| `approved` | `failed` | Execution failed | Diagnose; it is retried with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `approved` | `expired` | Execution window expired | Option 4 below |
| `auto_approved` | `pending` | Auto-approved, not executed (checklist mode with `execution.on_approval: wait`) | Start it: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `auto_approved` | `executing` / `success` | Auto-approved and already started (policy mode, or checklist mode with `execution.on_approval: execute`) | Continue flow (`executing` for over 60 s: like the `approved` row) |
| `auto_approved` | `failed` | Auto-approved, execution failed | Diagnose; it is retried with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `auto_denied` | - | Policies rejected automatically | Show failed policies, suggest fixes |
| `denied` | - | Rejected manually | Tell the user |
| `cancelled` | - | Cancelled | Tell the user |
| `expired` | - | The deadline to reply passed | Option 4 below |

Analyze `policy_context.policies[]` to find which policies failed (`passed: false`) and which conditions were not met (`evaluations[].result: "not_met"`). Conditions use MongoDB operators: `$gte`, `$lte`, `$eq`, `$or`, `$nor`, `$and`.

In checklist mode (`mode: "checklist"`, no `policy_context`), whether the scope starts by itself on approval is in the run: `np_list {entity: "approval/checklist", params: {id: "<approval_id>"}}` → `execution.on_approval` (`execute` starts by itself; `wait` waits for `np_create {entity: "approval/execute", id: "<approval_id>"}`). The spec's `definition.execution_trigger` decides it; the migration from policies seeds `any_approval` on `scope:create` and `scope:write`, so a migrated `scope:create` or `scope:write` starts on any approval. See `np_skill_read {name: "np-checklist"}`.

**Options by state:**

1. **`auto_denied` or `denied`**: fix and recreate with values that meet the policies, or escalate to an administrator
2. **`pending`**: tell the user to request approval through the right channel (Slack, nullplatform UI). In checklist mode, the run's items or the manual review. With permission, approve with `np_create {entity: "approval/approve", id: "<approval_id>", body: {}}` (check the body with `np_describe`; confirm first). Starting it (`np_create {entity: "approval/execute", id: "<approval_id>"}`) does **not** approve: on a `pending` approval it answers `400 CANNOT_EXECUTE` (`The approval request cannot be executed`; the reason, `Approval is not approved`, is the `message` of the can-execute check: `needs CLI: asking whether an approval can be executed`, no tool does it yet)
3. **`approved` + `execution_status: pending`**: the scope was approved but must be started: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user
4. **`expired`**, as `status` or as `execution_status`: read the scope first and go by its status, not the approval's, which reads `expired` once the deadline to reply passes even if it already ran. A scope still parked may stay there, and its approval can no longer be started or cancelled. Tell the user which case it is:
   - `pending_approval`, a creation: nothing was provisioned, but a new scope with the same name is refused while the parked one exists. Deleting the parked one may free the name, although "Delete a scope" asks for `active` or `failed`: with the user's OK, `np_delete {entity: "scope", id: "<scope_id>"}`, then read it. If it is not `deleted`, contact the platform team
   - `updating_approval`, a change to an existing scope, or its deletion: it did not go through. Do not recreate the scope; contact the platform team

#### Step 9c: If it stays in `pending`/`creating`: check entity hooks

If the scope stays in `pending` or `creating` for more than ~30 seconds and there is NO pending approval, a **`before` entity hook** may be blocking the operation.

Hooks for the scope NRN with `entity_name=scope`: `needs CLI: listing the entity hook instances of an NRN` — no tool does it yet. Use `np_read {entity: "entity_hook", id}` when the id is known, else the UI. Look at those with `status: "pending"` or `"failed"` (`id`, `status`, `entity_action`, `messages`).

If hooks are blocking:
- **`status: pending`**: the hook waits for an external service. Tell the user and wait.
- **`status: failed`**: the hook rejected the operation. Show `messages[]` to the user. Contact the platform team.
- **`status: recoverable_failure`**: recoverable failure; the system may retry automatically.

**NOTE**: approvals take precedence over hooks: they are evaluated first. If there is an approval AND hooks, the approval resolves first and then the hooks run.

#### Step 10: Pre-deployment checklist

Creating the scope leaves `asset_name: null`. A deployment needs the scope to have an `asset_name` **matching the `name` of some asset of the release being deployed**. Without it, creating the deployment fails with a misleading message (`"The scope and the release belongs to different applications"`, even if the scope and release `application_id` match).

**Recommended pattern:**

1. Get the assets of the build to deploy: `np_list {entity: "asset", filters: {build_id: "<build_id>"}}`. Each asset's `name` is a valid `asset_name` (e.g. `"main"`, `"docker-image-asset"`, or another name defined by the organization's build system).
2. Set it on the scope: `np_patch {entity: "scope", id: "<scope_id>", body: {"asset_name": "<asset_name>"}}`
3. Verify: `np_read {entity: "scope", id: "<scope_id>"}` and check `asset_name`.

> **Why it isn't set in the create:** the scope is created before choosing the build to deploy, so `asset_name` is not part of the scope create. The deploy flow in `deployments.md` step 5 repeats this requirement.

### Required fields (create scope)

- `application_id` (number): application id
- `name` (string): scope name (unique in the application)
- `type` (string): the `type` value of the chosen scope_type (e.g. `"web_pool_k8s"`, `"custom"`, `"serverless"`)
- `provider` (string): **IMPORTANT**: for native types (`web_pool_k8s`, `web_pool`, `serverless`), the scope_type's `provider_id` returns a simplified value (e.g. `"web_pool_k8s"`) that is **NOT valid** for the create. The right value for Kubernetes is `"AWS:WEB_POOL:EKS"`. To get the real provider, look at existing scopes in the same account: `np_list {entity: "scope", filters: {application_id: "<other_app_id>"}}`. For `custom` types, the scope_type's `provider_id` (UUID) is valid as is
- `dimensions` (object): must match the dimension values from step 4
- `requested_spec` (object): infrastructure spec
  - `cpu_profile` (string): CPU profile (e.g. `"standard"`)
  - `memory_in_gb` (number): memory in GB (e.g. `1`)
  - `local_storage_in_gb` (number): local storage in GB (e.g. `8`)
- `capabilities` (object): keys are **capability slugs** (not flat fields). Each capability has its own structure per its schema

### Field mapping: scope_type → create body

| Body field | Source |
|------------|--------|
| `type` | `scope_type.type` (e.g. `web_pool_k8s`) |
| `provider` | Native types: **do NOT use** `scope_type.provider_id` directly (e.g. `web_pool_k8s` gives 400). Read existing scopes for the real value (e.g. `AWS:WEB_POOL:EKS`). `custom` types: use `scope_type.provider_id` (UUID) |
| `capabilities.*` | Keys = capability `slug`, values per each capability's `definition` |

### Example body: Kubernetes (web_pool_k8s)

```json
{
  "application_id": "<app_id>",
  "name": "Production",
  "type": "web_pool_k8s",
  "provider": "AWS:WEB_POOL:EKS",
  "dimensions": {"environment": "production", "country": "argentina"},
  "requested_spec": {
    "cpu_profile": "standard",
    "memory_in_gb": 1,
    "local_storage_in_gb": 8
  },
  "capabilities": {
    "logs": {
      "throttling": {"unit": "line_seconds", "value": 1000, "enabled": false},
      "provider": "cloudwatch_logs"
    },
    "auto_scaling": {
      "enabled": false,
      "instances": {"amount": 1, "min_amount": 2, "max_amount": 10},
      "cpu": {"min_percentage": 30, "max_percentage": 50},
      "memory": {"target": 50, "enabled": false}
    },
    "metrics": {
      "custom_metrics_provider": "cloudwatch_metrics",
      "performance_metrics_provider": "cloudwatch_metrics"
    },
    "continuous_delivery": {"enabled": false},
    "memory": {"memory_in_gb": 1},
    "visibility": {"reachability": "public"},
    "kubernetes_processor": {"millicores": -1},
    "listener_protocol": {"name": "http"},
    "health_check": {
      "type": "http",
      "path": "/health",
      "configuration": {"timeout": 2, "interval": 5}
    },
    "scheduled_stop": {"timer": "3600", "enabled": false}
  }
}
```

### Example body: Scheduled Task (custom)

```json
{
  "application_id": "<app_id>",
  "name": "<scope_name>",
  "type": "custom",
  "provider": "<service_specification_uuid>",
  "dimensions": {"environment": "production"},
  "requested_spec": {
    "cpu_profile": "standard",
    "memory_in_gb": 1,
    "local_storage_in_gb": 8
  },
  "capabilities": {
    "ram_memory": 256,
    "cpu_millicores": 500,
    "cron": "0 3 * * *",
    "concurrency_policy": "Forbid",
    "retries": 6,
    "history_limit": 3,
    "continuous_delivery": {"enabled": false, "branches": ["main"]}
  }
}
```

> **NOTE**: the Scheduled Task body uses flat capabilities (not by slug) because it is `custom` with a provider UUID. The capabilities structure depends on the scope_type's `parameters.schema`.

### Body for a `custom` scope type: general pattern

`custom` scope types are the generic mechanism nullplatform offers for each organization to define its own types (e.g. specialized containers, batch jobs, static sites). The example above shows one case (Scheduled Task); for any other custom type, build the body with this pattern:

| Field | Value |
| --- | --- |
| `type` | Literal `"custom"` |
| `provider` | UUID of the scope_type (the `provider_id` from step 2). **Not** mapped to a fixed string as with native types |
| `dimensions` | Same as any scope |
| `requested_spec` | Same as any scope (`cpu_profile`, `memory_in_gb`, `local_storage_in_gb`) |
| `capabilities` | Object whose **keys and structure come from the scope_type's `parameters.schema`** |

#### How to read the scope_type's `parameters.schema`

The schema is in the step 2 response (`scope_type` list with `include: "capabilities,wildcard,available"`), inside `parameters.schema.properties`. Each property defines a field of `capabilities`:

- `required: [...]`: mandatory fields in `capabilities`.
- `properties.<field>.type`: value type (string, integer, boolean, object, array).
- `properties.<field>.default`: if it has a default, it can be omitted (the default is used).
- `properties.<field>.enum` / `oneOf[].const` / `anyOf[].const`: the valid values.
- `properties.<field>.properties`: nested structure (for objects).
- `properties.<field>.description` / `title`: useful text to present options to the user.

With these, build `capabilities.<field>` respecting type, required-ness and valid values. Fields with a default can be omitted safely.

### Prior reads

- Application: `np_read {entity: "application", id}`
- Scope types: `np_list {entity: "scope_type", filters: {nrn: "<app_nrn>", status: "active", include: "capabilities,wildcard,available"}}`
- Capabilities: `needs CLI: listing the scope capabilities an application can configure` — no tool does it yet; see step 3
- Dimensions: `np_list {entity: "dimension", filters: {nrn: "<app_nrn>"}}`
- Existing scopes: `np_list {entity: "scope", filters: {application_id}}`

### Response

- `id`: created scope id
- `status`: `pending` → `pending_approval` → `creating` → `active`
- `name`: scope name
- `slug`: generated URL-friendly identifier
- `application_id`: application id
- `type`: scope type (e.g. `web_pool_k8s`)
- `provider`: scope provider (e.g. `AWS:WEB_POOL:EKS`)
- `domain`: assigned domain (e.g. `app-name-production.org-account.nullapps.io`)
- `nrn`: full scope NRN
- `capabilities`: capabilities structured by slug
- `dimensions`: dimensions as sent

### Verify

- Scope state: `np_read {entity: "scope", id: "<scope_id>"}`
- Notifications generated (if it failed): `np_list {entity: "notification", filters: {nrn: "organization=<org_id>:account=<acc_id>", source: "entity"}}`

### Notes

- The scope is created in `pending`, may go to `pending_approval` if there are policies, then `creating` and finally `active`
- If it ends `failed`: check that the notification channels have `entity` in the source field
- Dimensions must match the dimension values configured in the organization
- The scope name must be unique within the application
- Creating a scope generates an `entity` notification processed by the agent through notification channels
- **`type` comes from `scope_type.type`**: `web_pool_k8s`, `custom`, `serverless`, `web_pool`
- **`provider` comes from `scope_type.provider_id`**: a fixed string or a UUID (with the native-type caveat above)
- **`requested_spec` is required** (cpu_profile, memory_in_gb, local_storage_in_gb)
- **Native types**: capabilities use slugs as keys (`visibility`, `auto_scaling`, `health_check`, etc.)
- **`custom` type**: capabilities follow the scope_type's `parameters.schema`
- `visibility.reachability` can only be chosen at creation, **it cannot be changed afterwards**
- Scope types vary between organizations/accounts. **Never assume specific types exist**; always discover through `scope_type`
- **Policies**: the organization may have policies that validate the scope (e.g. "production must be K8s", "production must have 2-4GB RAM"). Conflicts leave the scope in `pending_approval`. **Always read `approval` in step 5 to discover policies and meet them**
- **`asset_name`**: the scope is created without `asset_name` (`null`). It must be set before the first deployment. See `deployments.md` step 5. Typical values: `docker-image-asset` (K8s, EC2), `lambda-asset` (serverless)

### Example policies (reference)

**IMPORTANT**: policies vary per organization. ALWAYS read `approval` with the application NRN to discover current policies before creating scopes. This table is only a reference of previously discovered policies.

| Environment | Policy | Condition |
|-------------|--------|-----------|
| stress-test | [SRE] Should be EC2 | `scope_type = web_pool` |
| stress-test | [FinOps] Memory 1-2 GB | `memory_in_gb >= 1 AND <= 2` |
| stress-test | [FinOps] Should Have Schedule Stop | `scheduled_stop.enabled = true`, `timer = "3600"` |
| production | [SRE] Should only be K8S | `scope_type = web_pool_k8s` |
| production | [FinOps] Memory 2-4 GB | `memory_in_gb >= 2 AND <= 4` |

**NOTE on `available: false`**: `available` on scope_type is informational only and does NOT block creation. A scope_type with `available: false` can be used normally. The nullplatform UI shows all active types without filtering by `available`.

### Policy anti-patterns

| Bad | Why | Good |
|-----|-----|------|
| Create scopes without reading policies | Falls into `pending_approval`, needs manual approval | Use the `approval/dry-run` to validate before creating (step 5) |
| Assume arbitrary memory values (e.g. 1 GB) | May violate FinOps policies that require specific ranges | Review policies to know the valid ranges per environment |
| Not enabling `scheduled_stop` in stress-test | A FinOps policy may require it | Read policies and enable `scheduled_stop` if required |

---

## @action Dry-run a scope against the policies

Validates a scope configuration against the organization's policies **without creating** the scope. It lets you check that the configuration meets every policy before creating the scope.

This is the same endpoint the nullplatform frontend uses to show real-time policy feedback while the user fills in the scope creation form (through its BFF proxy).

### Request

`np_create {entity: "approval/dry-run", body: {...}}` (creates nothing; needs this connection's token to allow it because it is a create call)

### Body

```json
{
  "nrn": "<application_nrn>",
  "action": "scope:create",
  "dimensions": {
    "environment": "stress-test",
    "country": "uruguay"
  },
  "requested": {
    "id": null,
    "name": "Stress Test Uruguay",
    "type": "web_pool_k8s",
    "dimensions": {
      "environment": "stress-test",
      "country": "uruguay"
    },
    "application_id": 4,
    "capabilities": {
      "memory": { "memory_in_gb": 1 },
      "scheduled_stop": { "timer": "3600", "enabled": true },
      "visibility": { "reachability": "public" },
      "health_check": { "type": "http", "path": "/health", "configuration": { "timeout": 2, "interval": 5 } },
      "auto_scaling": { "enabled": false, "instances": { "amount": 1, "min_amount": 2, "max_amount": 10 } },
      "continuous_delivery": { "enabled": false }
    }
  }
}
```

### Body fields

- `nrn` (required): application NRN
- `action` (required): `"scope:create"` to validate scope creation
- `dimensions` (required): scope dimensions (environment, country)
- `requested` (required): the full scope that would be created, with the **same structure as the scope create body**
  - `type`: scope type (`web_pool`, `web_pool_k8s`, `serverless`, `custom`)
  - `capabilities`: scope capabilities (memory, scheduled_stop, visibility, etc.)

### Response

```json
{
  "policies": [
    {
      "id": 12345,
      "name": "[SRE] Stress-test Scopes Should be EC2",
      "conditions": { "scope.type": "web_pool" },
      "selector": {},
      "evaluations": [
        { "criteria": { "scope.type": "web_pool" }, "result": "not_met" }
      ],
      "passed": false,
      "selected": true
    }
  ],
  "action": "approve" | "manual",
  "approvalAction": {
    "id": 12346,
    "entity": "scope",
    "action": "scope:create",
    "dimensions": { "environment": "stress-test" },
    "onPolicySuccess": "approve",
    "onPolicyFail": "manual",
    "policies": [...]
  }
}
```

### Key response fields

- `action`: **`"approve"`** = all policies pass, the scope will be auto-approved | **`"manual"`** = some policy failed, manual approval will be required
- `policies[]`: each evaluated policy
  - `name`: descriptive name (e.g. "[SRE] Stress-test Scopes Should be EC2")
  - `conditions`: evaluated conditions, in **dot notation** (e.g. `scope.type`, `scope.capabilities.memory.memory_in_gb`)
  - `evaluations[]`: result per criterion, `result`: `"met"` | `"not_met"`
  - `passed`: boolean, whether the policy passed
  - `selected`: boolean, whether the policy applies to the context (based on dimensions)
- `approvalAction`: the configured approval action, including `onPolicySuccess` and `onPolicyFail`

### Frontend behavior

The frontend calls this endpoint **on every field change** of the scope creation form (debounced). By response:

- **`action: "approve"`**: green check: "This scope complies with your organization's policies and can be created right away."
- **`action: "manual"`**: red X: "This scope has conflicts with your organization's policies and your changes will require manual review." + "See conflicts" button
  - "See conflicts" opens a modal with each policy (pass/fail) and a "See policy" option showing the JSON
  - The modal offers "Close" or "Create anyway" (creates the scope knowing it will land in `pending_approval`)

### Mapping UI → API (scope creation form)

| UI field | API field (`requested`) |
|----------|-------------------------|
| Environment (dropdown) | `dimensions.environment` (lowercase, e.g. `"stress-test"`) |
| Country (dropdown) | `dimensions.country` (lowercase, e.g. `"uruguay"`) |
| Name (text) | `name` (auto-generated: "{Environment} {Country}") |
| Target: Server instances | `type: "web_pool"` |
| Target: Kubernetes | `type: "web_pool_k8s"` |
| Target: Serverless | `type: "serverless"` |
| Target: Scheduled Task | `type: "custom"` |
| RAM Memory (dropdown) | `capabilities.memory.memory_in_gb` |
| Visibility: Internet | `capabilities.visibility.reachability: "public"` |
| Visibility: main Account | `capabilities.visibility.reachability: "private"` |
| Scheduled Stop: Enabled + Timer | `capabilities.scheduled_stop.enabled: true`, `.timer: "3600"` |
| Health Check: Path | `capabilities.health_check.path` |
| Continuous Deployment | `capabilities.continuous_delivery.enabled` |

### Notes

- **Always use it before creating a scope** to avoid `pending_approval`
- `requested` accepts the same structure as the scope create: iterate adjusting capabilities until `action` is `"approve"`
- `$gte`/`$lte` conditions indicate ranges (e.g. `{"$gte": 1, "$lte": 2}` = between 1 and 2 GB)
- If no approval actions are configured for the environment, the dry-run may return an error: it means there are no policies and the scope will be created without validation

---

## @action Change a scope

Changes an existing scope. Allows changing capabilities, requested_spec, tier, asset_name and name.

### Mandatory flow

> Discovery uses `np_read` / `np_list`. The write uses `np_patch`.

#### Step 1: Current state of the scope

`np_read {entity: "scope", id: "<scope_id>"}`

Check:
- `status` must be `active` (a scope in `creating`, `failed`, `deleted` cannot be changed)
- Note the current values of `capabilities`, `requested_spec`, `tier`, `asset_name`

#### Step 2: Identify what to change

Ask the user which field(s) to change. Changeable fields:

| Field | Description | Example |
|-------|-------------|---------|
| `name` | Scope name | `"Production Argentina v2"` |
| `tier` | Priority: `important`, `default` | `"important"` |
| `asset_name` | Asset for deployments | `"docker-image-asset"` |
| `requested_spec` | CPU, memory, storage | `{"memory_in_gb": 2}` |
| `capabilities` | Scope configuration | See structure below |

**NOT changeable after creation:**
- `type` (web_pool_k8s, custom, etc.)
- `provider`
- `dimensions`
- `capabilities.visibility.reachability` (public/private)

#### Step 3: If capabilities change, get the full current capabilities

From the step 1 scope take `capabilities`.

**IMPORTANT**: the capabilities patch does a partial merge. Send only the capabilities to change; the others stay. But inside each capability, send the full structure.

Example: to change only memory from 1GB to 2GB:
```json
{"capabilities": {"memory": {"memory_in_gb": 2}}}
```

Example: to change auto_scaling:
```json
{
  "capabilities": {
    "auto_scaling": {
      "enabled": true,
      "instances": {"amount": 1, "min_amount": 2, "max_amount": 5},
      "cpu": {"min_percentage": 30, "max_percentage": 70},
      "memory": {"target": 50, "enabled": false}
    }
  }
}
```

#### Step 4: Check against policies (if applicable)

If the change affects fields evaluated by policies (memory, scheduled_stop, type), validate with the dry-run:

`np_create {entity: "approval/dry-run", body: {"nrn": "<app_nrn>", "action": "scope:create", "dimensions": <scope_dimensions>, "requested": <full scope with the changes>}}`

#### Step 5: Confirm with the user

Show a friendly summary:

> I'll change the scope **Production Argentina** (ID: 5):
>
> - **Memory**: 1 GB -> 2 GB
> - **Auto-scaling**: disabled -> enabled (min: 2, max: 5)
>
> Confirm?

#### Step 6: Execute

`np_patch {entity: "scope", id: "<scope_id>", body: {...}}`

#### Step 7: Verify

`np_read {entity: "scope", id: "<scope_id>"}`

Check the changed fields updated correctly. If the scope goes to `updating`, monitor until it is back to `active`.

### Body fields (patch)

Send only the fields to change:

```json
{
  "name": "New name",
  "tier": "important",
  "asset_name": "docker-image-asset",
  "requested_spec": {
    "cpu_profile": "standard",
    "memory_in_gb": 2,
    "local_storage_in_gb": 8
  },
  "capabilities": {
    "memory": {"memory_in_gb": 2},
    "auto_scaling": {"enabled": true, "instances": {"amount": 1, "min_amount": 2, "max_amount": 5}},
    "scheduled_stop": {"timer": "3600", "enabled": true}
  }
}
```

### Examples (bodies for `np_patch {entity: "scope", id: 5}`)

```json
{"asset_name": "docker-image-asset"}
```
Change `asset_name` (prerequisite for the first deployment).

```json
{"capabilities": {"memory": {"memory_in_gb": 2}}}
```
Change memory.

```json
{"capabilities": {"auto_scaling": {"enabled": true, "instances": {"amount": 1, "min_amount": 2, "max_amount": 10}, "cpu": {"min_percentage": 30, "max_percentage": 50}, "memory": {"target": 50, "enabled": false}}}}
```
Enable auto-scaling.

```json
{"capabilities": {"scheduled_stop": {"timer": "3600", "enabled": true}}}
```
Enable scheduled stop.

### Notes

- The patch is partial: only the fields sent are updated
- Capability changes may need a re-deploy to apply (depends on the provider)
- `requested_spec.memory_in_gb` changes may take the scope through `updating`
- **`visibility.reachability` CANNOT be changed** after creating the scope
- `asset_name` is used often in the deploy flow (see deployments.md step 5)
- If the patch triggers unmet policies, the scope may go to `pending_approval` (approval action `scope:write`). Read `np_list {entity: "approval", filters: {nrn: "<scope_nrn>"}}` for the approval and its policies
- If the scope stays in `pending`/`updating` with no progress, check entity hooks for the scope NRN with `entity_name=scope` (no list tool here, see step 9c)

---

## @action Delete a scope

Deletes a scope. Deletion destroys all associated infrastructure (instances, the scope's services).

### Mandatory flow

#### Step 1: Check the scope state

`np_read {entity: "scope", id: "<scope_id>"}`

Check:
- `status` must be `active` or `failed` (a scope in `creating` or `deleting` cannot be deleted)
- Note `name`, `dimensions` and `type` to confirm with the user

#### Step 2: Check there are no active deployments

`np_list {entity: "deployment", filters: {scope_id: "<scope_id>", status: "running"}}`

If there are deployments in `running`:
- **Warn the user** that deleting the scope destroys the active deployments
- Recommend finalizing the deployments first (patch status=finalizing)
- If the user insists, proceed with the warning

#### Step 3: Check associated links

`np_list {entity: "link", filters: {nrn: "<scope_nrn>"}}`

If there are active links on the scope:
- Tell the user the links are deleted along with the scope
- List the affected services

#### Step 4: Confirm with the user

Show a clear summary of what will be destroyed:

> **WARNING: destructive and irreversible operation**
>
> I'll delete the scope **Production Argentina** (ID: 5):
>
> - **Type**: Kubernetes
> - **Dimensions**: environment=production, country=argentina
> - **Active deployments**: 1 (will be destroyed)
> - **Links**: 2 (will be deleted)
>
> This deletes all associated infrastructure. It cannot be undone.
>
> Confirm? (type "yes, delete" to confirm)

**Ask for explicit, emphatic confirmation** since it is destructive.

#### Step 5: Execute

`np_delete {entity: "scope", id: "<scope_id>"}`

#### Step 6: Verify

`np_read {entity: "scope", id: "<scope_id>"}`

The scope should go to `deleting` and eventually `deleted`. If it stays in `deleting` for a long time, check the service actions:

`np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {limit: 5}}` (if the scope has an `instance_id`)

### DELETE behavior

- **Response**: `np_delete {entity: "scope", id}` returns an **empty body** (HTTP 204) on success. No confirmation JSON.
- **Rename**: on deletion the scope is renamed automatically to `deleted-{timestamp}-{name}` (e.g. `deleted-1772074494275-Production Argentina`)
- **Status `failed`**: if infra deprovisioning fails (e.g. error deleting the ingress in K8s), the scope stays `failed` with the name already renamed to `deleted-...`. Read it with messages (`np_list {entity: "scope", filters: {application_id, include_messages: true}}`) for the specific error.
- **Scopes without `instance_id`**: scopes that never had infrastructure provisioned (`instance_id: null`) can fail to delete because there are no service actions to check. The errors show in the scope's `messages[]` (with `include_messages`).

### Notes

- Deletion is **asynchronous**: the scope goes through `deleting` before `deleted`
- Deletion destroys: instances, load balancers, DNS records, and any scope resource
- The parameters associated with the scope are deleted
- The links are unlinked/deleted
- If the scope has `running` deployments, they are destroyed with no rollback window
- **It cannot be undone**: to recover, create a new scope from scratch
- Deletion may trigger a `scope:delete` approval. If the scope doesn't go to `deleting`, read `np_list {entity: "approval", filters: {nrn: "<scope_nrn>"}}` for a pending approval
- If the scope is blocked with no approval, check entity hooks for the scope NRN with `entity_name=scope` (no list tool here, see step 9c)
