# Test Environment Setup

Resolve the execution mode first (`docs/execution-modes.md`). Sections "Prerequisites" through
"Diagnostic" are **agent mode**; CI mode is the last section and needs no agent.

## Prerequisites

### Local Agent

Run `np-agent-local-setup` first (`np_skill_read {name: "np-agent-local-setup"}`). It covers np-agent installation, API key, repo symlinked in `~/.np/`, and running the agent locally. `needs CLI`: the agent is a process on the user's machine.

Do NOT duplicate agent installation instructions here.

### Active application in nullplatform

For a complete E2E test (create service + link) an active application in nullplatform is needed. The service is created "inside" an app, and the link connects that app to the cloud resource.

Ask the user:

> Do you have an active application in nullplatform where to create the service? I need the app name or NRN.

To find one: `np_list {entity: "application", filters: {...}}` (`np_describe {entity: "application"}` lists the filters).

Without an active app:
- You can test the service **create** (creates the cloud resource)
- You CANNOT test **links** (they require an app to connect the service to)

## Flow

### 1. Verify service is registered

`needs CLI: local files`: `service_definition_<name>` must be in `nullplatform/main.tf`; it is packaged if that module carries a `package` block. The platform side is step 2.

If not registered, suggest `/np-service-craft register <name>` first.

### 2. Verify service spec exists in API

`np_list {entity: "service_specification", filters: {nrn: "organization=<org_id>", limit: 50}}`. From the result, look for the slug.

If not found, the user applies terraform first (`needs CLI: tofu`): `tofu init && tofu apply` in `nullplatform/`.

### 3. Verify agent is running

Platform side: `np_list {entity: "controlplane/agent"}`. From the result, take the agent's tags and its last heartbeat/status.
Process side: `needs CLI: local agent log` (`/tmp/np-agent.log` must show a recent heartbeat or ping). If not running, instruct the user to start it.

### 4. Verify routing

**Both models** — binding tags are in `nullplatform-bindings/main.tf` (`needs CLI: local files`) as `tags_selectors`, or on the channel: `np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}`. Compare the channel's selectors with the agent's tags (from step 3 or its `--tags`). They must match for notifications to route. Packaging does not remove this step.

**Packaged, additionally** — the package slug must be in the agent's
`worker_orchestrated_packages`, the image's registry in `worker.allowedRegistries` (which
defaults to `public.ecr.aws/nullplatform/*` and nothing else), and the channel's entrypoint
must exist in the image. None is checked at `tofu apply`; all fail only when the first
action tries to start a worker.

### 5. Cloud provider credentials and permissions

**BEFORE creating a service instance**, ask the user:

> The service you're going to test will create cloud resources (e.g., S3 buckets, RDS instances, IAM users, etc). For it to work:
>
> 1. Do you have an active cloud provider session? (e.g., `aws sso login`, `az login`)
> 2. Does the user/role you're logged in with have the necessary permissions to create the resources defined by the service?
>
> Review `deployment/main.tf` and `permissions/main.tf` of the service to see what terraform resources will be created and what permissions are needed.

If the user confirms, the session is checked by the user (`needs CLI: cloud CLI`):

**AWS**: `aws sts get-caller-identity` must show the correct account/role
**Azure**: `az account show` must show the correct subscription

If the service uses a specific profile, verify it's configured in `values.yaml` (`aws_profile`, etc) and that the session is active for that profile.

### 6. Step-by-step testing

1. Apply terraform (if not done), in order — both models — `needs CLI: tofu`, user runs in `nullplatform/` then `nullplatform-bindings/`: `tofu init && tofu apply`.
2. Create the service instance from the UI: Nullplatform UI -> Applications -> choose app -> Services -> Add Service. Select the service, configure parameters, Create.
3. Watch the agent logs — `needs CLI: local agent log` (`tail -f /tmp/np-agent.log`, user side).
4. Verify execution: `np_list {entity: "notification", filters: {nrn: "<app_nrn>", source: "service", include_results: true}}`. From the result, take the most recent notifications and their `results` (exit code, output).
5. If failed: fix the script, then resend: `/np-service-craft resend-notification <notification_id>` (writes: `np_create {entity: "notification/resend", id: "<notification_id>", body: {}}`, confirm with the user first).

### 7. Testing links

Requires service in `active` state first: `np_read {entity: "service", id: "<service_id>"}`, check `status`.

1. Create link: UI -> App -> Services -> click active service -> Add Link
2. If link stays `pending` without action, create the action instance manually (writes need this connection's token to allow them; confirm with the user):
   - `np_list {entity: "action_specification", filters: {link_specification_id: "<link_spec_id>"}}`, find the "create" spec.
   - `np_create {entity: "link/action", params: {linkId: "<link_id>"}, body: {specification_id: "<create_spec_id>"}}`
3. Watch agent logs for link execution (`needs CLI: local agent log`); the notification results (step 6.4) show the exit code.
4. Verify permissions applied and link outputs written: `np_read {entity: "link", id: "<link_id>"}`, check status and attributes.

### 8. Tearing a test service down

Delete the **instance through its `delete` action**, not by deleting the entity. The API
refuses the direct delete on a service whose specification defines one:

> This service has a defined delete action spec. To maintain infrastructure consistency, use
> the correct 'delete' action to remove it.

That guard exists because only the action runs the workflow that destroys the cloud
resources; deleting the entity would orphan them.

1. Find the delete spec: `np_list {entity: "action_specification", filters: {service_specification_id: "<spec_id>"}}`.
2. `np_create {entity: "service/action", params: {serviceId: "<service_id>"}, body: {specification_id: "<delete_spec_id>"}}` (writes: only if the token allows them; confirm first).

Only then destroy the terraform (`needs CLI: tofu`). Note that the terraform API key may lack
permission over service instances (403 on the `service` entity) even though it can create specifications
and packages — provider and CLI keys carry different permissions.

### 9. Diagnostic

- **Notification delivered but no execution**: package model — check the package slug is in
  `worker_orchestrated_packages` and the registry in `worker.allowedRegistries`; legacy —
  check tags match
- **Worker starts then dies mid-apply**: `worker_memory_limit` (2Gi default; the chart's own
  default OOMs for packages running real IaC tooling)
- **exitCode 1, empty output**: SERVICE_PATH resolution failed (see troubleshooting.md)
- **Resend without recreating**: `/np-service-craft resend-notification <id>`
- **Check notification result**: `np_list {entity: "notification", filters: {nrn: "<nrn>", source: "service", include_results: true}}`

> A notification status `success` does NOT mean the script succeeded. It means the dispatch to the agent was successful. The actual exit code is in the notification's `results`.

## CI mode (github channel)

No agent, no image. Two levels of testing.

### A. Run the handler locally with a captured context

`needs CLI: np` — the user runs it; the agent prepares the context.

1. Capture a real payload once — from a previous notification of any service in the NRN, or
   by creating a throwaway instance and reading its notification:
   find one with `np_list {entity: "notification", filters: {nrn: "<nrn>", source: "service"}}`, then read it with `np_read {entity: "notification", id: "<id>", filters: {include_context: true}}` (if `np_read` does not take it, check `np_describe`). Return the result as JSON for the user to save as `/tmp/np-ctx.json`.
   Edit `notification.parameters`, `notification.service.specification.slug` and
   `notification.type` to describe the case under test. The shape is documented in the
   notification manager's github doc.
2. The user runs exactly what the workflow runs, from the repo checkout:
   ```bash
   export NULLPLATFORM_API_KEY=<key with service/action permissions on the NRN>
   export NP_ACTION_CONTEXT="$(cat /tmp/np-ctx.json)"
   np service-action exec --live-report --live-output --script <path-to-handler>
   ```
   `--live-report` PATCHes the **real** action referenced in the context. Use a context from
   a test instance, never from a production one.
3. Cloud credentials come from the user's shell here, from OIDC or secrets in CI. A handler that
   works locally and fails in CI usually differs only in that.

### B. Verify a real dispatch

1. Create a test instance in the UI (or through the API: service + its create action, see `docs/register-service-ci.md` step 5).
2. `np_read {entity: "notification", id: "<id>", ...}` / list with `include_results: true` → `results` shows 204 = GitHub accepted the dispatch.
3. The run: `needs CLI: gh` — `gh run list -R <owner>/<repo> --workflow <workflow_id> --branch <reference> -L 3`, then `gh run watch <run_id>` / `gh run view <run_id> --log-failed`.
4. `np_read {entity: "service", id: "<service_id>"}` → active, attributes carry the exports.
5. If failed: fix, push to `<reference>`, then `/np-service-craft resend-notification <id>`.

A resend re-dispatches the same context — the fastest loop once the workflow exists. Tear the
instance down through its `delete` action, as in section 8.
