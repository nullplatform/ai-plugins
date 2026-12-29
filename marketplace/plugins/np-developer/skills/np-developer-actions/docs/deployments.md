# Deployments

Deployment operations in nullplatform: create and manage deployments.

Writes (`np_create`, `np_patch`) go through only if this connection's token allows them. Confirm with the user first.

**Two limits of the tools here, used throughout this doc:**
- `np_read` takes no query params, so `?include_messages=true` is not reachable through it. Use `np_list` with `include_messages: true` and filters that narrow to the one entity (e.g. `np_list {entity: "deployment", filters: {scope_id, include_messages: true}}`, then take the deployment you want from the result).
- Starting and cancelling an approval are tool calls (`np_create {entity: "approval/execute", id}`, `np_create {entity: "approval/cancel", id}`). Asking for manual review of a checklist and asking whether an approval can be executed have no tool (see the gaps flagged in steps 10a and 10a-CHK).

## @action Create a deployment

Creates a new deployment in a scope.

### Mandatory deployment flow

**IMPORTANT**: a deployment needs prior discovery. Do NOT assume values. Follow these steps in order:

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

From the NRN take `organization_id` and `account_id`.

#### Step 2: Available scopes

`np_list {entity: "scope", filters: {application_id: "<app_id>"}}`

Keep `status: "active"` (ignore `failed`, `deleted`, `stopped`).

Show the user the available scopes:

| Name | ID | Environment | Status |
|------|----|-------------|--------|
| Production | <scope_id_1> | production | active |
| Staging | <scope_id_2> | staging | active |

**Ask the user which scope to deploy to.**

> **Lake alternative (preferred)**: includes `asset_name`, needed later:
> ```sql
> SELECT id, name, scope_slug, status, type, provider, asset_name
> FROM core_entities_scope FINAL
> WHERE _deleted = 0 AND application_id = {app_id:UInt64} AND status = 'active'
> ORDER BY name
> ```

#### Step 3: Available builds

`np_list {entity: "build", filters: {application_id: "<app_id>", status: "success", sort: "created_at:desc", limit: 10}}`

Show the user the available builds:

| Build ID | Branch | Commit | Date |
|----------|--------|--------|------|
| <build_id_1> | main | a1b2c3d | 2026-02-12 |
| <build_id_2> | develop | e4f5g6h | 2026-02-11 |

**Ask the user which build to deploy.**

> **Lake alternative**: lets you search by branch:
> ```sql
> SELECT id, status, branch, commit, description, created_at
> FROM core_entities_build FINAL
> WHERE _deleted = 0 AND app_id = {app_id:UInt64} AND status = 'successful'
> ORDER BY created_at DESC LIMIT 10
> ```
> Filter by branch: `AND branch ILIKE {branch:String}`

#### Step 4: Releases of the chosen build

`np_list {entity: "release", filters: {application_id: "<app_id>", build_id: "<build_id>"}}`

If the build has a release, use it. If not, create one first (see `## @action Create a release` below).

> **Lake alternative**:
> ```sql
> SELECT id, semver, build_id, status, created_at
> FROM core_entities_release FINAL
> WHERE _deleted = 0 AND app_id = {app_id:UInt64}
> ORDER BY created_at DESC LIMIT 10
> ```

#### Step 5: Check the scope's asset_name

**IMPORTANT**: the scope must have `asset_name` set to deploy. If `asset_name` is `null`, the deployment fails with a confusing error: `"The scope and the release belongs to different applications"`.

`np_read {entity: "scope", id: "<scope_id>"}`

Check `asset_name` is not `null`. Typical values: `"docker-image-asset"`, `"lambda-asset"`.

If `asset_name` is `null`, set it before deploying: `np_patch {entity: "scope", id: "<scope_id>", body: {"asset_name": "docker-image-asset"}}`

To know which assets exist, read the release: `np_read {entity: "release", id: "<release_id>"}`

The available assets depend on the application's template. Common:
- `docker-image-asset`: for K8s and EC2 scopes
- `lambda-asset`: for serverless scopes

**Ask the user which asset to use if there is more than one.**

#### Step 6: Pre-deploy analysis

Before deploying, gather the scope's current state to inform the user.

##### 6a: Active deployment of the scope

`np_read {entity: "scope", id: "<scope_id>"}`. From the scope take:
- `active_deployment`: id of the current active deployment (if any)
- `domain`: the scope's public URL (if applicable)
- `capabilities.health_check`: path and health check configuration
- `capabilities.visibility.reachability`: `public` or `private`

Recent deployments of the scope:
`np_list {entity: "deployment", filters: {scope_id: "<scope_id>", sort: "created_at:desc", limit: 5}}`

##### 6b: Deploy type (initial vs blue-green)

If the scope **has no** `active_deployment` (null or absent):
- It is an **initial** deploy (first time). No traffic switch.
- Tell the user: "This is the first deployment in this scope. Resources will be created from scratch."

If the scope **has** `active_deployment`:
- It is a **blue-green** deploy with traffic switch.
- Read the active deployment to know which version runs: `np_list {entity: "deployment", filters: {scope_id: "<scope_id>", include_messages: true}}` and take the one whose id is `active_deployment`.
- Take its `release_id` and read the release for the version: `np_read {entity: "release", id: "<active_release_id>"}`
- Tell the user the version change: "Current version: vX.Y.Z → New version: vA.B.C"

##### 6c: Compare messages with the previous deployment

Earlier finished deployments in the scope are a reference for which events to expect and how long they took. Review the `messages` of the last successful one (`status: finalized`) as a baseline for monitoring.

##### 6d: Parameter changes

Current parameters of the scope:
`np_list {entity: "parameter", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>:scope=<scope_id>"}}`

If parameters changed since the last deploy, tell the user which ones this deployment will apply.

#### Step 7: Build the questionnaire

Ask the user:

1. **Target scope**: options from step 2
2. **Build/Release**: options from steps 3-4
3. **Asset**: if the scope has no `asset_name`, which asset to use

#### Step 8: Confirm with the user

Show a friendly summary. Do NOT show technical details (tool, JSON).

Example:

> I'll deploy the application **orders-api** with:
>
> - **Scope**: Production (Kubernetes, public)
> - **Release**: v0.0.1 (build of commit `75083ad` on branch `main`)
> - **Asset**: docker-image-asset
> - **Domain**: orders-api-production.org-main.nullapps.io
> - **Type**: Initial deploy (first time in this scope)
>
> Confirm?

Ask for explicit confirmation.

#### Step 9: Execute

`np_create {entity: "deployment", body: {...}}`

**If it returns "already a running deployment"**: the scope has a previous deployment in `running` that must be finalized first. See section `## Error: "already a running deployment"` below.

#### Step 10: Monitor the deployment

**IMPORTANT**: after creating the deployment, monitor its progress. It goes `creating_approval` → `creating` → `waiting_for_instances` → `running` → (user finalizes) → `finalizing` → `finalized`

**CRITICAL - DO NOT FINALIZE AUTOMATICALLY**: when the deployment reaches `running` with 100% traffic, do NOT patch it to `finalizing` without the user's explicit confirmation. Finalizing **destroys the previous version's infrastructure** and removes instant rollback. nullplatform keeps both versions running for up to 2 hours, allowing instant automatic rollback in that period. Only finalize if the user explicitly confirms they don't need the rollback window.

Check the state (repeat every 15-30 seconds):
`np_list {entity: "deployment", filters: {scope_id: "<scope_id>", include_messages: true}}` and take the deployment (or `np_read {entity: "deployment", id}` when messages are not needed).

**CRITICAL - `creating_approval` is NOT monitored from the deployment**: while an approval is open, `deployment.status` stays STUCK in `creating_approval`; polling it tells nothing (it doesn't even change when the checklist finishes evaluating or fails). Once you see `creating_approval`, stop polling the deployment and go STRAIGHT to step 10a: progress and completion signals live in the approval (policy mode) or the checklist run (checklist mode). Poll the deployment again only once the approval is `approved`/`auto_approved` and the deployment started.

#### Step 10a: If the deployment stays in `creating_approval`

`creating_approval` means the deployment waits for an approval, which may be evaluated by **policies** (classic mode) or by **checklist** (the new mode).

**MANDATORY first step: detect the mode BEFORE choosing a flow** (skipping it is the typical cause of waiting for something that will never happen):

`np_list {entity: "approval", filters: {nrn: "<deployment_nrn>"}}`. From `results[0]` take `id`, `status`, `mode`, `checklist`.

- `mode: "checklist"` → go STRAIGHT to step **10a-CHK** (below). There is no `policy_context`; everything about policies (10a.1–10a.4) does NOT apply.
- `mode: "policy"` or `null` → follow this policy flow (10a.1 onward).

**IMPORTANT**: the **approval** itself cannot be done from this skill: it is an organizational process through external channels (Slack, nullplatform UI, etc.). Once approved, **starting the deployment** is `np_create {entity: "approval/execute", id: "<approval_id>"}`: a write, so confirm with the user first; it goes through only if this connection's token allows it. Otherwise the user starts it from the nullplatform UI.

##### 10a.1: Approval state via the API

Use the deployment NRN (from the deployment create response) to find the approval:

`np_list {entity: "approval", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>:scope=<scope_id>:deployment=<deployment_id>"}}`

From the result take:

- `status`: `pending` | `approved` | `auto_approved` | `auto_denied` | `denied` | `cancelled` | `expired`
- `execution_status`: `pending` | `executing` | `success` | `failed` | `expired`
- `policy_context.policies[]`: evaluated policies and whether they passed
- `policy_context.action`: `auto` (auto-approved/auto-denied) | `manual` (needs human approval)

**Interpret the result:**

| `status` | `execution_status` | Meaning | Action |
|----------|--------------------|---------|--------|
| `pending` | `pending` | Waiting for human approval | Ask for approval through the right channel |
| `approved` | `pending` | Approved, waiting to start | Start it: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `approved` | `executing` | Running | Wait. If it stays `executing`, the question is whether it can be executed again (`needs CLI: asking whether an approval can be executed` — no tool does it yet: read `execution_status` and its age from the approval instead): `can_execute: true` means whatever was running it died (over 60 s): retry with `np_create {entity: "approval/execute", id: "<approval_id>"}` or cancel with `np_create {entity: "approval/cancel", id: "<approval_id>"}`, after confirming with the user; `false` + `Approval is already executed` means it is still running |
| `approved` | `success` | Done | Continue flow |
| `approved` | `failed` | Execution failed | Diagnose; it is retried with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `approved` | `expired` | Execution window expired | Option 4 below |
| `auto_approved` | `*` | Policies passed, auto-approved (the engine starts it) | Continue flow; with `failed`, or `executing` for over 60 s, like the `approved` rows |
| `auto_denied` | - | Policies rejected automatically | Show failed policies, suggest fixes |
| `denied` | - | Rejected manually | Tell the user |
| `cancelled` | - | Cancelled | Tell the user |
| `expired` | - | The deadline to reply passed | Option 4 below |

Analyze `policy_context.policies[]` to find which policies failed (`passed: false`) and which conditions were not met (`evaluations[].result: "not_met"`).

**Options by state:**

1. **`auto_denied` or `denied`**: fix and recreate with values that meet the policies, or escalate to an administrator
2. **`pending`**: tell the user to request approval through the right channel (Slack, nullplatform UI). If they have permission, approve with `np_create {entity: "approval/approve", id: "<approval_id>", body: {}}` (check the body with `np_describe {entity: "approval/approve", include_body_schema: true}`; confirm first)
3. **`approved` + `execution_status: pending`**: the deployment was approved but must be started: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user (or the user starts it from the nullplatform UI)
4. **`expired`**, as `status` or as `execution_status`: read the deployment first and go by its status, not the approval's, which reads `expired` once the deadline to reply passes even if it already ran. A deployment still in `creating_approval` may stay there, and its approval can no longer be started or cancelled. Tell the user; if they still want it, create a new deployment: the parked one does not block it. Not when it has a `deployment_group_id` and its group (`np_read {entity: "deployment_group", id: "<deployment_group_id>"}`) is still in `creating_approval`: the group's approval can still start this deployment, so settle the group instead of creating another

##### 10a-CHK: Approvals in checklist mode

If the approval has `mode: "checklist"`, there is NO `policy_context`: the evaluation lives in a **checklist run**. The approval row carries a summary in `checklist` (`aggregate_status`, `final_outcome`, `outcome_reason`, `items_summary`) and the full detail is read with:

`np_list {entity: "approval/checklist", params: {id: "<approval_id>"}}`

What matters in the result:

- `items[]`: each item with `id`, `title`, `description`, `behavior` (`gate` blocks, `informational` doesn't), `status` (`passed`/`failed`/`pending`/`skipped`) and, for conditions, `state.details.query`: the **expected condition** in mongo-like format (e.g. `{"build.metadata.coverage": {"$gte": 80}}`). This is what the checklist validates and why.
- `context_snapshot`: the context it was evaluated against (same addressing as the queries: `build.metadata.coverage` in the query is read from `.build.metadata.coverage` here). Comparing query vs snapshot says EXACTLY which value failed.
- `action_config.on_checklist_fail`: `deny` | `pending` (default) | `manual`: decides what happens on failure. With `deny` the approval ends `auto_denied` (terminal, no `ask_for_manual`); with `pending` the agent loop below applies (retryable fail, nobody notified); with `manual` a fail goes STRAIGHT to classic review (no retryable fail: it is already in the waiting room, only waiting for approval or cancelling remains).
- A **deployment group** whose gated deployments depend on ONE checklist action has one common run with that action (the group's approval carries it in `approval_action_id`), covering only those deployments: in the run, `deployments` and `deployment_group.deployments_amount` count only the gated ones, while the approval still lists the whole group. A deployment whose scope has no approval action is not evaluated.
- A **deployment group** whose deployments depend on DIFFERENT checklist actions has ONE composite run, with no single action or spec: `specification_id` is `null`, the group's approval has `approval_action_id: null`, the entries (one per action, with its spec and its deployments) are in `specification_snapshot.specifications[]`, and every item id carries the prefix `s<n>__` (`s2__coverage_gate`). `action_config.on_checklist_fail` is the effective one and `action_config.specifications[]` holds each entry's. An entry with `deny` that fails fails the whole run; one with `manual`/`pending` waits for the others. Detail: `np_skill_read {name: "np-checklist"}`.
- A **deployment group** that mixes checklist deployments with others gated by policies (NOT supported) or by a person (an action with neither a checklist nor policies) has NO run: each checklist deployment has its own. The group is not approved until every deployment with a checklist ends approved. While one of their runs is still open, the group cannot be denied directly: cancel it instead. A checklist that fails with `deny` denies the whole group, unless the group has an approval action of its own. Detail: `np_skill_read {name: "np-checklist", path: "docs/concepts/modes.md"}`.
- `available_actions`: available verbs (`ask_for_manual`, `cancel`, `override`).
- `execution`: `{ trigger, automatic_run, on_approval }`: what the approval does with the deployment once approved. `on_approval: execute` → it starts by itself; `wait` → it waits for someone to start it (`np_create {entity: "approval/execute", id: "<approval_id>"}`). `trigger` is the spec's `definition.execution_trigger` (`explicit` if not declared) and `automatic_run` says whether no person or external system took part in the run. The API computes it with the same rule it executes by: read it, don't re-derive it (full rule: `np_skill_read {name: "np-checklist"}`).

**Monitor the RUN (not the deployment) until it resolves:**

While the checklist evaluates (external items running analysis, agents auditing, etc.) the deployment stays stuck in `creating_approval` and the approval in `pending`: the ONLY place progress shows is the run. Repeat the `approval/checklist` read every 10-15 seconds WHILE `aggregate_status` is `pending_items` / `pending_aggregation`. From each result take `aggregate_status`, `final_outcome`, `outcome_reason`, and count the items by `status`.

**Termination condition: the run FINISHED when `aggregate_status` is `resolved`** (or `pending_override`, which waits for a human decision). Then `final_outcome` says the result and you continue with the table below. Typical signs that there is nothing more to wait for:

- `aggregate_status: resolved` + `final_outcome: approve` → the approval becomes `auto_approved`. Whether the deployment starts by itself is `execution.on_approval`: `execute` → it already started (`execution_status` `executing` → `success`; back to step 10 to monitor the deployment); `wait` → it waits for someone to start it (`np_create {entity: "approval/execute", id: "<approval_id>"}`; table below).
- `aggregate_status: resolved` + `final_outcome: fail` → NOTHING else will change by itself: the deployment stays in `creating_approval` forever. Go NOW to the agent loop or `ask-for-manual` per the table; waiting more is a mistake.
- `aggregate_status: pending_override` → a gate failed and an override item is pending: a human decision, stop polling in a loop.
- Individual items `failed` while the run is still `pending_items` → items may still be missing, but you can already read the failed items' `state.details` to prepare the fix.

**Interpret states (checklist mode):**

| approval `status` | `checklist.final_outcome` | Meaning | Action |
|---|---|---|---|
| `auto_approved` | `approve` + `execution.on_approval: execute` | Gates passed and the deployment started by itself | Monitor the deployment (step 10); with `execution_status: failed`, retry with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `auto_approved` | `approve` + `execution.on_approval: wait` | Gates passed, start missing | Start it: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user |
| `approved` | `approve_with_override` | A gate failed and an override unblocked it | By `execution.on_approval`, like the two rows above (only `any_approval` starts by itself) |
| `pending` | `null` (aggregate `pending_items`) | Manual/external items pending | List the run's pending `items[]`. A person answers the manual ones in the nullplatform UI (rule 4 below) |
| `pending` | `fail` + `on_checklist_fail: pending` | **Retryable fail**: nobody was notified | Agent loop (below) |
| `pending` | `fail` + `outcome_reason: requested_manual_review` | Already escalated to classic review | Wait for human approval; then start it, unless `execution.on_approval: execute` (`any_approval`): then the reviewer's approve starts it |
| `auto_denied` | `fail` (action with `deny`) | Gates failed, denied | Fix the cause and recreate the deployment |
| `expired` | any | The deadline to reply passed | Same as in policy mode: option 4 of step 10a.1 |

**Agent loop for the retryable fail** (the design case: the checklist is an educational gate, e.g. compliance with architecture decisions, and an agent can resolve it alone without bothering a human):

1. Read WHAT failed and WHAT was expected: from the `approval/checklist` result take the failed gates (`items` with `status: "failed"` and `behavior: "gate"`: `id`, `title`, `description`, `state.details.query` as the expectation) and the `context_snapshot` (`build`, `release`, `user`).
2. Fix the cause in the code/metadata (meet the expected query: raise coverage, comply with the architecture policy, etc.). This happens outside this server: the user changes the code.
3. Withdraw this attempt and redeploy: the new deployment re-evaluates the checklist. Cancelling is `np_create {entity: "approval/cancel", id: "<approval_id>"}`, after confirming with the user. Then a normal `np_create {entity: "deployment"}` with the corrected build.
4. LAST RESORT, the gate genuinely needs a human exception: `needs CLI: asking for manual review of a checklist` (`ask-for-manual`) — no tool does it yet: the user does it from the nullplatform UI, giving the `reason` why the gate can't be met. It turns the approval into CLASSIC review (waiting room), notifies the reviewers (only now: the retryable fail notifies nobody), and once approved it is started with `np_create {entity: "approval/execute", id: "<approval_id>"}`, unless `execution.on_approval: execute` (`any_approval`): then the reviewer's approve starts it.

Rules for the agent:

1. **ALWAYS prefer fix-and-redeploy** over `ask-for-manual`: the checklist exists to teach the standard, not to generate exception requests.
2. `ask-for-manual` is requester-only: it works only with the same identity that created the deployment.
3. A failed `informational` item does NOT block: spend no effort on it.
4. The checklist's `manual` items are answered by a person, in the nullplatform UI; each item's validations decide who may. Whether this connection's identity may answer one is the item's `actionable_by_me` in the run, not the approval's `first_pending_actionable_by_me`, which is computed for the requester whoever reads it. If the user asks why an identity cannot answer: `np_skill_read {name: "np-checklist", path: "docs/operations/manual-approvals.md"}`.

##### 10a.2: Show evaluated policy detail

From the approval's `policy_context.policies[]`, show the user:

| Policy | Condition | Result |
|--------|-----------|--------|
| `name` | `conditions` (readable) | passed: true/false |

This lets the user understand WHY manual approval was required.

##### 10a.3: Where to approve

Notification channels of the account:

`np_list {entity: "notification/channel", filters: {nrn: "organization=<org_id>:account=<account_id>"}}`

Keep the results whose `source` includes `"approval"`. These channels receive approval notifications and say where the user can approve.

**Approval channel types:**

| Type | Where to approve | Example |
|------|------------------|---------|
| `slack` | The Slack channel in `configuration.channels` | The channel has a message with Approve/Deny buttons |
| `http` | External webhook that processes the approval automatically | URL in `configuration.url` |
| `agent` | An agent evaluates and decides automatically | The agent uses policies to auto-approve or reject |

**Tell the user:**

1. The active approval channels found
2. Type and destination (e.g. "There is a Slack channel `#approvals` where you can approve")
3. That they can also approve from the **nullplatform UI** (app → scope → pending deployment)

##### 10a.4: Monitor until approved and started

Repeat the approval read every 15-30 seconds: `np_list {entity: "approval", filters: {nrn: "<deployment_nrn>"}}`

When the approval reaches `status: approved`:
- If `execution_status: pending`: start the deployment with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user
- If `execution_status: executing` or `success`: it already started. Continue to step 10b/10c (deployment monitoring)
- If `execution_status: failed`: the callback failed; it is retried with `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user

**Expected result of step 10a**: the user knows the approval state, which policies failed, WHERE to approve, and how to start the deployment once approved.

**If the deployment is cancelled by policies** (status goes to `cancelled` from `creating_approval`):
- The policies evaluated and rejected automatically
- Common causes: coverage below the required threshold, critical vulnerabilities in the build
- Tell the user and suggest: fix the build, or deploy manually from the UI

#### Step 10b: If the deployment fails

If the status is `failed`:

1. Get the scope's `instance_id`: `np_read {entity: "scope", id: "<scope_id>"}`
2. The service's actions: `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {limit: 10}}`
3. For each action with `status=failed`, get the messages: `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {id: "<action_id>", include_messages: true}}`

**Common errors:**

| Symptom | Probable cause | Diagnosis |
|---------|----------------|-----------|
| `creating_approval` then `cancelled` | Policies reject (coverage, vulns) | Check build quality, deploy from the UI |
| `creating_approval` with `auto_denied` | Policies rejected automatically | Check the approval's `policy_context.policies[]` to see what failed |
| Approval `pending` with `checklist.final_outcome: fail` | Retryable checklist fail (checklist mode, `on_checklist_fail: pending`) | Read the failed gates of the run, fix the cause, cancel and redeploy (step 10a-CHK) |
| Approval `expired` | The deadline to reply, or the window to start it, passed | Read the deployment: it may still be in `creating_approval` (step 10a.1, option 4) |
| `failed` with no messages | The agent didn't process the notification | Check notification channels and the agent |
| BackOff events in messages | Container crashes on start | Check logs: health check path, port, environment variables |
| Timeout in `deploying` | Health check doesn't answer | Check `initial_delay_seconds`, the app's port |
| `finalized` but the app doesn't answer | App started but has errors | Check application logs (`np_logs`) |
| Stays in `pending`/`creating` with no progress | `before` entity hook blocking | Entity hooks of the deployment NRN with `entity_name=deployment`: look for `status: pending/failed`. `needs CLI: listing the entity hook instances of an NRN` — no tool does it yet: only `np_read {entity: "entity_hook", id}` when the id is known; otherwise check the UI |
| Traffic switch doesn't advance | `deployment:write` entity hook blocking | Same as above: look for hooks with `on: write` |

#### Step 10c: When the deployment reaches `running` (healthy instances, 0% traffic)

**CRITICAL - TRAFFIC DOES NOT MOVE AUTOMATICALLY**: when the deployment reaches `running`, the new instances are running and healthy but have **0% traffic**. The previous version keeps 100%. Traffic **NEVER** moves by itself: the agent **MUST** move it explicitly with a patch to the deployment. Without this step the new version runs without receiving traffic.

This is the moment to decide the traffic switch strategy.

**Ask the user:**

- **Option 1: "Gradual rollout with monitoring (Recommended)"**: move traffic in stages (10% → 50% → 100%) checking logs, metrics and health check at each step. Safer, catches problems before committing all traffic.
- **Option 2: "Fast rollout to 100%"**: move all traffic at once. Faster, but problems hit all users immediately.

##### Option 1: Gradual rollout with monitoring

Switch traffic in stages. At each stage:

1. **Move traffic to the percentage:** `np_patch {entity: "deployment", id: "<deployment_id>", body: {"strategy_data": {"desired_switched_traffic": <percentage>}}}`
2. **Wait ~30 seconds** for traffic to settle
3. **Check the health check**: needs CLI: HTTP GET to `https://<domain><health_check_path>` (the tools here can't fetch a URL). Ask the user to check it, or rely on logs and metrics.
4. **Check logs for errors:** `np_logs {application_id: "<app_id>", scope_id: "<scope_id>", limit: 50}`; and `np_metrics {application_id, scope_id}` (`http.error_rate`, `http.response_time`)
5. **Tell the user** the state of each stage before the next

**Suggested stages:**

| Stage | Traffic | Check |
|-------|---------|-------|
| 1 | 10% | Health check + logs. If errors, ask whether to continue or roll back |
| 2 | 50% | Health check + logs. Look for increased errors or latency |
| 3 | 100% | Health check + logs. Full final check |

**If problems appear at any stage**, tell the user and ask:

- **Rollback**: patch with `{"strategy_data": {"desired_switched_traffic": 0}}`
- **Continue anyway**: go to the next stage at the user's risk

##### Option 2: Fast rollout to 100%

`np_patch {entity: "deployment", id: "<deployment_id>", body: {"strategy_data": {"desired_switched_traffic": 100}}}`

Check health check and logs once done.

#### Step 10d: After traffic switch to 100%: ask about finalization

Once traffic is at 100% and the deployment is stable, **the previous version keeps running in parallel**. This allows instant rollback.

**Ask the user:**

- **Option 1: "Keep the rollback window (Recommended)"**: don't finalize. The previous version stays ~2 hours. If problems appear, rollback is instant from the UI or via the API (patch with `desired_switched_traffic: 0`). nullplatform finalizes automatically on expiry.
- **Option 2: "Finalize now"**: destroy the previous version immediately. Only choose with full confidence in the deploy. **This action is irreversible.**

If the user keeps the rollback window, tell them:

1. The deployment stays `running` and is fully functional
2. The previous version is cleaned up automatically in ~2 hours
3. To roll back: the nullplatform UI, or patch the deployment with `{"strategy_data": {"desired_switched_traffic": 0}}`

If the user chooses to finalize: `np_patch {entity: "deployment", id: "<deployment_id>", body: {"status": "finalizing"}}`

#### Step 11: Post-deploy verification

When the deployment reaches `running` with 100% traffic (or `finalized`):

##### 11a: Health check (if the scope is public)

If the scope has `capabilities.visibility.reachability: "public"` and `domain` is not null: needs CLI: HTTP GET to `https://<domain><health_check_path>` (the tools here can't fetch a URL). `<domain>` comes from `np_read {entity: "scope", id}` and `<health_check_path>` from `capabilities.health_check.path` (typically `/health`). Give the user the URL to check.

If it answers OK (e.g. `{"status":"ok"}`), the app runs correctly. If not, investigate logs and deployment messages.

##### 11b: Application logs and metrics

`np_logs {application_id: "<app_id>", scope_id: "<scope_id>", limit: 50}`; `np_metrics {application_id, scope_id}`

Check that there are no errors in the post-deploy logs.

##### 11c: Compare with the previous deployment

If step 6c got the previous deployment's messages, compare:

- Phase times (creating, waiting_for_instances, finalizing)
- Count and type of events (probe failures, node scheduling, image pulls)
- Any new or unexpected event absent in the previous deploy

Tell the user about significant differences.

---

### Prerequisite: asset_name on the scope

**CRITICAL**: before creating a deployment, the scope MUST have `asset_name` set. Without it the API returns the confusing error: `"The scope and the release belongs to different applications"`.

Check with `np_read {entity: "scope", id}` and if `asset_name` is `null`, patch the scope first.

### Required fields (create deployment)

- `scope_id` (number): target scope id
- `release_id` (number): release to deploy

### Optional fields

- `application_id` (number): application id (inferred from the scope if not sent)
- `description` (string): deployment description

### Typical body

```json
{
  "scope_id": "<scope_id>",
  "release_id": "<release_id>"
}
```

### Prior reads

- Application: `np_read {entity: "application", id}`
- Scopes: `np_list {entity: "scope", filters: {application_id}}`
- Builds: `np_list {entity: "build", filters: {application_id, status: "success", sort: "created_at:desc", limit: 10}}`
- Releases: `np_list {entity: "release", filters: {application_id, build_id}}`
- Active deployment: `np_list {entity: "deployment", filters: {scope_id, sort: "created_at:desc", limit: 1}}`

### Response

- `id`: created deployment id
- `status`: `pending` initially
- `scope_id`: scope id
- `application_id`: application id
- `release_id`: release id
- `deployment_group_id`: group id (if applicable)

### Verify

- Deployment state: `np_list {entity: "deployment", filters: {scope_id, include_messages: true}}`
- If it failed, diagnose via service actions: `np_read {entity: "scope", id}` → `instance_id` → `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}, filters: {limit: 10}}` → the failed action with `filters: {id, include_messages: true}`

### Notes

- **`asset_name` on the scope is MANDATORY** for deployments. Without it, a confusing error. See step 5
- A deployment is blue-green: creates new instances, switches traffic, cleans up the old ones
- The service's actions show the steps: `start-blue-green`, `switch-traffic`, `finalize-blue-green`
- `status: finalized` means the process ended, but check messages for errors
- If there are no successful builds, the user must trigger a build first (outside this skill)
- Multi-scope deployments create a `deployment_group` grouping the individual deployments
- **Policies**: if the org has policies (e.g. coverage >= 80%, no critical vulnerabilities), the deployment stays in `creating_approval` and needs manual approval through an external channel (Slack, UI)
- **Deployment approval is an external organizational process** (Slack, UI), but starting after approval is a tool call: `np_create {entity: "approval/execute", id: "<approval_id>"}`, after confirming with the user
- Typical assets: `docker-image-asset` (K8s, EC2), `lambda-asset` (serverless)
- **Error "already a running deployment"**: see the errors section below

---

## @action Create a release

Creates a release from a build. A release is needed to deploy.

### Mandatory flow

1. Get the successful build to deploy (step 3 of the deployment flow)
2. Check whether a release already exists for that build (step 4)
3. If not, create one: `np_create {entity: "release", body}`

### Required fields

- `build_id` (number): build to create the release from
- `application_id` (number): application id
- `status` (string): **MANDATORY**: must be `"active"`. Without it the API returns 400 with `"Missing parameter: status"`

### Typical body

```json
{
  "build_id": "<build_id>",
  "application_id": "<app_id>",
  "status": "active"
}
```

### Response

- `id`: created release id
- `status`: `active`
- `build_id`: associated build
- `application_id`: application id
- `assets`: generated assets (docker-image-asset, lambda-asset, etc.)

### Common errors

| Error | Cause | Solution |
|-------|-------|----------|
| 400 `Missing parameter: status` | `"status": "active"` was not sent | Add `"status": "active"` to the body |

---

## @action Start an approved deployment

Starts a deployment that was already approved. Whether the deployment starts by itself on approval or waits for this call depends on the mode:

- **Policy mode**: an `auto_approved` (policies passed) starts by itself; an `approved` (a person approved) stays in `execution_status: pending` waiting for the execute.
- **Checklist mode**: the spec's `definition.execution_trigger` decides, and the run read (`np_list {entity: "approval/checklist", params: {id}}`) reports it in `execution.on_approval`: `execute` → starts by itself; `wait` → stays `pending` waiting for the execute. Without the field in the spec, it waits for the execute.

A deployment that belongs to a `deployment_group` does not start from its own approval: the group's approval starts it.

The group's approval request is gated by the checklist actions of its deployments' scopes. If they all share one checklist action, the group has a regular checklist run with that action, covering only the deployments it gates (a deployment whose scope has no approval action is not evaluated). If they differ, the group has one composite run with an entry per action (read `specification_snapshot.specifications[]`; the request's `approval_action_id` is `null`): see rule 15 of `np-checklist`. A group that mixes checklist deployments with others gated by policies (not supported) or by a person has no run: what approves or denies it is in step 10a-CHK. Configure the scopes of a group to use one mode.

**Tool:** `np_create {entity: "approval/execute", id: "<approval_id>"}` (no body). It is a write: confirm with the user first, and it goes through only if this connection's token allows it. `needs CLI: asking whether an approval can be executed` — no tool does it yet: work it out from the approval as described below.

### When it applies

When an approval has:
- `status`: `approved` or `auto_approved`, and
- `execution_status`: `pending` (approved, not started), `failed` (the callback failed: the same execute retries it, in both modes) or `executing` for which `can_execute` says `true` (over 60 s: whatever was running it died mid-callback; it can also be cancelled with `np_create {entity: "approval/cancel", id: "<approval_id>"}`).

The platform answers it in one call, `{ can_execute, message }`; `false` + `"Approval is already executed"` means the deployment already started (`success`, or `executing` for under 60 s). `needs CLI: asking whether an approval can be executed` — no tool does it yet: read `execution_status` and its age from the approval instead.

### What it does

- **It does not approve**: on a non-approved (`pending`) approval it answers `400 CANNOT_EXECUTE`: the body says `The approval request cannot be executed`; the reason is the `message` of the can-execute check above (`Approval is not approved`).
- **One callback per approval**: it takes the row with compare-and-set (`pending` | `failed` | stale `executing` → `executing`) before sending the callback. If someone else took it first (another Start, a pipeline, the reviewer's approve), it sends nothing and answers `200` with the row as is.
- **Idempotent**: with `success`, or `executing` for under 60 s, it answers `200` with the row as is, with no second callback. Repeating the execute does nothing.
- **10 s budget** for the whole callback. It ends `success` or `failed`; after a timeout it does not retry (the PATCH may have gone through) and stays `failed`, retryable with another execute.
- **`deployment_group`**: the group's approval is saved as soon as the callback answers and the children are updated afterwards, best-effort. The group can be `success` with the children `approved` + `pending`: what starts is the group, and its callback already went in.

### Flow

1. Read the deployment's approval:
   `np_list {entity: "approval", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>:scope=<scope_id>:deployment=<deployment_id>"}}`
2. Take the approval `id`
3. Check from `status` and `execution_status` that it can be executed (see "When it applies"; `can_execute` has no tool)
4. Confirm with the user, then start it: `np_create {entity: "approval/execute", id: "<approval_id>"}`
5. Verify afterwards: `np_read {entity: "approval", id: "<approval_id>"}`; `execution_status`: `executing` → `success` (started) or `failed` (the callback failed or passed the 10 s; retried with the same execute). Then monitor the deployment (step 10b/10c).

---

## Error: "already a running deployment"

When creating a deployment, if the scope already has a deployment in `running` (with active traffic), the API returns a 400:

```
"already a running deployment"
```

### Cause

The scope has a previous deployment that was not finalized. nullplatform allows only one active deployment per scope. The previous one must be finalized before creating a new one.

### Solution

1. Find the deployment in `running`: `np_list {entity: "deployment", filters: {scope_id: "<scope_id>", status: "running"}}`
2. Confirm with the user that they want to finalize the previous deployment (this destroys the old version and removes instant rollback)
3. Finalize it: `np_patch {entity: "deployment", id: "<old_deployment_id>", body: {"status": "finalizing"}}`
4. Wait until the old deployment reaches `status: finalized`: `np_read {entity: "deployment", id: "<old_deployment_id>"}`
5. Then create the new deployment normally

### Important note

If the previous deployment is `running` with 100% traffic, finalizing is safe as long as the new version is ready to deploy. Finalizing destroys the old version's instances, so make sure the user understands they lose instant rollback.

---

### Cross-entity context (lake)

One query shows the full state of deployments with scope, release and build:

```sql
SELECT d.id AS deploy_id, d.status AS deploy_status, d.created_at,
       s.name AS scope_name, s.status AS scope_status,
       r.semver, b.branch, b.commit
FROM core_entities_deployment AS d FINAL
JOIN core_entities_scope AS s FINAL ON d.scope_id = s.id
LEFT JOIN core_entities_release AS r FINAL ON d.release_id = r.id
LEFT JOIN core_entities_build AS b FINAL ON r.build_id = b.id
WHERE d._deleted = 0 AND s._deleted = 0
AND d.nrn LIKE {app_pattern:String}
ORDER BY d.created_at DESC LIMIT 10
```

with `params: {app_pattern: "%application=<app_id>%"}`. This replaces 4+ sequential API calls (deployment → scope → release → build).

### Deployment audit (lake)

Who created or changed deployments:

```sql
SELECT entity_id, user_email, method, url, date
FROM audit_events
WHERE entity = 'deployment' AND method = 'POST'
AND nrn LIKE {app_pattern:String}
ORDER BY date DESC LIMIT 20
```

`audit_events` has no `_deleted` and needs no `FINAL` (append-only table).
