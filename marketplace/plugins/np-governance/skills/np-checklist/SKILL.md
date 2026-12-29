---
name: np-checklist
description: Author, link, test and read Nullplatform approval checklists, and answer their manual items. Use when the user asks to create, validate, update or delete a checklist specification (formerly "checklist template"), link one to an approval action, dry-run it, read a checklist run (items, events, logs), approve, reject or withdraw a manual item or apply an override, ask for manual review, write or debug the endpoint or workflow behind an external item or validation, or find out why an approval request waits, failed or did not start its action.
mcp:
  status: partial
  ported_from: 7f464c0
  needs_cli:
    - "validate a definition without saving it (POST /approval/checklist/specification/validate): not in the public API tools; the save is the check"
    - "answer a manual item: approve, reject, withdraw, override (PATCH /approval/{id}/checklist/items/{itemId}): not in the public API tools"
    - "ask for manual review (POST /approval/{id}/checklist/ask-for-manual): not in the public API tools"
    - "checklist events (GET /approval/{id}/checklist/events?types=&limit=&after_sequence=): not in the public API tools"
    - "checklist item logs (GET /approval/{id}/checklist/items/{itemId}/logs?level=&limit=): not in the public API tools"
    - "retry an external item that ended failed or timed_out (POST /approval/{id}/checklist/items/{itemId}/retry): not in the public API tools; no step of the skill sends it"
    - "can_execute (GET /approval/{id}/can_execute): not in the public API tools"
    - "approval list filters mode and limit (GET /approval?mode=checklist&limit=): np_list ignores them; keep the rows whose mode is checklist"
    - "terraform apply of the checklist resources, where the organization manages approvals with Terraform: return the HCL for the user to apply"
  drop:
    - scripts/_lib.sh
    - scripts/ask_for_manual.sh
    - scripts/create_specification.sh
    - scripts/delete_specification.sh
    - scripts/dry_run_specification.sh
    - scripts/get_run.sh
    - scripts/get_specification.sh
    - scripts/list_events.sh
    - scripts/list_item_logs.sh
    - scripts/list_runs.sh
    - scripts/list_specifications.sh
    - scripts/manual_approve_item.sh
    - scripts/remove_action_specification.sh
    - scripts/set_action_specification.sh
    - scripts/update_specification.sh
    - scripts/validate_specification.sh
---

# np-checklist

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

A checklist is a way for an approval action to decide its requests: a **specification** lists items (`condition`, `manual`,
`external`, `group`), each a `gate`, `informational` or `override`. A request that meets an action with a linked
specification gets a **run**: it evaluates the items and derives an outcome. This skill authors specifications, links them,
tests them, reads runs and answers manual items. Checklists are in early release and may not be enabled for every
organization; a user who wants them on reaches out to the nullplatform team.

Authentication, URLs and pagination are the server's. When a tool reports an authentication problem, call `np_auth_status`.
Writes (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them: confirm with the user
before each one. The documents of this skill are read with `np_skill_read {name: "np-checklist", path: "docs/…"}`.

## Critical Rules

Each rule is the short form of a fact that one file owns. Read the owner before you act on the rule.

1. **Every call is a tool of this server, with the entities of "Operations and their calls".** An operation with no tool is a gap: say `needs CLI: <what>` at that point, in words, and say what is done in its place (what to read instead, or that the user does it in the nullplatform UI). Never present such a step as done, and never name a tool, an entity or a parameter that `np_describe` does not report.
2. **Infrastructure changes only via IaC.** The specification and its link to an action are modeled in the Terraform provider (`nullplatform_checklist_specification`, `nullplatform_approval_action_checklist_specification_association`). Before creating or changing a specification or an association that your organization manages with Terraform, read `np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}`. There the change is HCL (`needs CLI: terraform apply`; return the HCL for the user to apply). The write tools are for organizations that do not use Terraform, for a sandbox, and for an exception the user authorizes.
3. **Ids are opaque and never ordered.** "Latest" comes from `created_at` or `version`; use ids as returned and never send one on create. Owner: `docs/concepts/model.md`.
4. **One action, one mode.** An action runs on a checklist or on policies, never both: linking to an action with policies is `409`. Moving an action to a checklist is not an operation of this skill: for Terraform, follow the provider's guide (`https://registry.terraform.io/providers/nullplatform/nullplatform/latest/docs/guides/migrate-approval-policies-to-checklist`); otherwise, reach out to the nullplatform team. Owner: `docs/concepts/modes.md`.
5. **A run keeps the specification and context it started with.** Read the run's `specification_snapshot`, never the live specification, to know what was evaluated. Owner: `docs/concepts/model.md`.
6. **A version is immutable.** Every update mints a new id and the action keeps the old one until you link the new one. Owner: `docs/concepts/model.md`.
7. **Check the definition before every create and before every update that sends one, and read `warnings[]` after every save.** A mistyped key saves and does nothing. Validating a definition without saving it has no tool here (`needs CLI`), so check the draft against the rules by reading it, and take the save's `422` and `warnings[]` as the server's verdict. Owner: `docs/operations/specifications-crud.md`.
8. **Every item has `type`, `behavior` and a `title`**; `severity` is `critical`, `major`, `minor` or `info`; the ids `and`, `or`, `not`, `true` and `false` are reserved; an `external` item needs `external.kind`. Owner: `docs/concepts/item-types.md`.
9. **Condition paths carry no `context.` prefix**: `build.metadata.coverage.lines.percent`. Only `{{ context.* }}` placeholders in `external.inputs` keep it. Owner: `docs/concepts/item-types.md`.
10. **An override matters once one gate fails.** Declare it at the top level: an `any` group rejects it and an `all` group makes it an OR term. A custom `aggregation.expression` ignores overrides. Owners: `docs/concepts/item-types.md`, `docs/concepts/aggregation.md`.
11. **Anyone who can read the approval request can answer a manual item; its validations narrow who.** Rules that read the actor gate approve, reject and withdraw. Four-eyes is `actor.user_id` `$ne` `"$approval.requested_by"`, with no `.id`. `actor.can_approve` keeps an item for approvers. `require_comment` applies to approve and reject. Owners: `docs/concepts/inputs-and-validations.md`, `docs/concepts/permissions.md`.
12. **Ask "can I answer?" of the run read with the reader's own token**: `items[].actionable_by_me`. Read through this server, it answers for the identity behind this connection (`np_auth_status`). The list's `checklist.items_summary.first_pending_actionable_by_me` is computed for the requester, not the reader. Owner: `docs/operations/manual-approvals.md`.
13. **Read item states in `items[]` of the run read** (`items[].status`, `items[].state`). Owner: `docs/operations/runs-inspection.md`.
14. **On a deployment group, an item that reads the deployment runs once per deployment.** Sign each child by its own id from `items[].id`; an answer sent to the group's id is `400`. Owner: `docs/concepts/item-types.md`, "One item per deployment".
15. **A deployment group gated by different checklist actions has one composite run**: no single specification, item ids prefixed `s<n>__`. A group that mixes a checklist with policies (not supported) or with a person has no run, and a checklist that denies its deployment denies the group. Owner: `docs/concepts/modes.md`.
16. **An external validation dispatches the notification action `checklist:item:validation_dispatched`** and a workflow closes it with the plugin `np-checklist-validation-resolve`. Owner: `docs/concepts/inputs-and-validations.md`, "External validations".
17. **`on_checklist_fail` on the action (`deny`, `pending`, `manual`; unset reads `pending`) decides what a failed run does to the request.** `pending` notifies nobody until someone asks for manual review. It is the `on_checklist_fail` argument of `nullplatform_approval_action` in Terraform; where the action is not managed there, `np_patch {entity: "approval/action", id: <action_id>, body: {on_checklist_fail: "manual"}}`, with the user's explicit OK. Owners: `docs/concepts/modes.md` (choosing), `docs/operations/request-lifecycle.md` (operating).
18. **Approval does not have to start the action.** `definition.execution_trigger` decides; read `execution.on_approval` on the run read. Starting it is `np_create {entity: "approval/execute", id: <approval_id>, body: {}}`, with the user's OK. Owners: `docs/concepts/modes.md`, `docs/operations/request-lifecycle.md`.
19. **Ask the user first** before every write, and before each of these whoever sends it: asking for manual review (it notifies reviewers and cannot be undone), a cancel and an execute (`docs/operations/request-lifecycle.md`), a link and an unlink (a link changes the live gate for every new request: `docs/operations/action-association.md`), a delete (`docs/operations/specifications-crud.md`), and an answer to a manual item on their behalf (`docs/operations/manual-approvals.md`).
20. **Match errors on the `status` and the `title`**, never on a `code`: a business error body has none (it has `type`, `status`, `title`, `detail`, `message`, often an `id`, and, on a `422`, `errors[]`). A missing permission's `403` carries the generic `code: "forbidden"` and the title "Insufficient permission"; a `403` with another title is a business refusal, not a role question. Owner: `docs/operations/troubleshooting.md`.
21. **Names and titles are sentence case with spaces** (ids keep their machine shape). Owner: `docs/operations/specifications-crud.md`, "Titles and names".
22. **NRNs are `<type>=<id>` pairs joined by single colons**: `organization=1:account=2:namespace=3`. The API refuses a double colon with `400` "Illegal NRN string" before validating anything.
23. **When the action creates a deployment or a deployment group, an external check or validation reads the environment from `details.deployments[]`: every deployment, and an empty list is refused.** Reading only the first one can approve production by looking at another environment. Any other action, an update to a deployment included, brings no list: the owner says what to read there. On a deployment group `deployment_dimensions` is absent and `item_id` may start with `s<n>__`; the callback takes `callback_url` as it arrived. Owner: `docs/concepts/external-dispatch.md`.

## Operations and their calls

These are the operations the skill uses, and no others. A row marked `needs CLI` has no tool on this server yet: the row
says what is done in its place.

| What the skill does | Call |
|---|---|
| List specifications | `np_list {entity: "approval/checklist/specification", filters: {nrn, status?, "name:contains"?, limit?, offset?}}` |
| Create a specification | `np_create {entity: "approval/checklist/specification", body: {nrn, name, description?, definition}}` |
| Read one specification | `np_read {entity: "approval/checklist/specification", id}` |
| Update a specification | `np_patch {entity: "approval/checklist/specification", id, body: {name?, description?, definition?}}` |
| Delete a specification | `np_delete {entity: "approval/checklist/specification", id}` |
| Validate a definition without saving it | `needs CLI`: no tool does it yet. Read the draft against the rules; the save is the server's check (`422`, `warnings[]`) |
| Link a specification to an approval action | `np_create {entity: "approval/action/checklist_specification", params: {action_id}, body: {checklist_specification_id}}` |
| Unlink the specification of an approval action | `np_delete {entity: "approval/action/checklist_specification", params: {action_id}}` |
| Read an approval action | `np_read {entity: "approval/action", id}` |
| Set what a failed run does on an approval action (`on_checklist_fail`) | `np_patch {entity: "approval/action", id, body: {on_checklist_fail}}` |
| Dry-run a request against the checklist of its action | `np_create {entity: "approval/dry-run", body: {nrn, action, approval_mode, context, entity?, entity_id?, dimensions?}}` |
| List approval requests | `np_list {entity: "approval", filters: {nrn, status?}}`. `mode` and `limit` are not filters the tool sends (`needs CLI`): keep the rows whose `mode` is `checklist` |
| Read one approval request | `np_read {entity: "approval", id}` |
| Read the checklist run of a request | `np_list {entity: "approval/checklist", params: {id: <approval_id>}}` |
| Read the events of a run | `needs CLI`: no tool reads them yet. Read the run: its items carry their `status`, `sub_status`, `message`, `state` and who answered |
| Read the logs of an item | `needs CLI`: no tool reads them yet. Read the item's `status`, `message` and `state` in the run |
| Answer a manual item: approve, reject, withdraw, override | `needs CLI`: no tool does it yet. The reviewer answers it in the runner of the nullplatform UI |
| Ask for manual review | `needs CLI`: no tool does it yet. The requester asks for it in the nullplatform UI |
| Retry an external item that ended `failed` or `timed_out` | No tool, and no step of this skill does it |
| Report the result of an external validation (the validation callback) | A workflow does it, not a call of this skill |
| Ask whether an approved request can still be started (`can_execute`) | `needs CLI`: no tool does it yet. Work it out from the request's `status` and `execution_status` and the action's execute window |
| Cancel a request | `np_create {entity: "approval/cancel", id, body: {}}` |
| Start the approved action | `np_create {entity: "approval/execute", id, body: {}}` |
| Approve or deny a request in manual review | The reviewer's call: the card's links, or `np_create {entity: "approval/approve", id, body}` and `np_create {entity: "approval/deny", id, body}` when the user is that reviewer and asks for it |

## What a call answers

- A read or a save answers the response body. A `204` (a delete, an unlink) has no body.
- An API error is a body with a numeric `status` of 400 or more and a `title`, then `detail` and, on a `422`, one
  `errors[]` entry per failure, each with a `rule`, a `validation_id` or a `path`, and a `message`.
- Warnings are `warnings[]` of a successful answer, each `{ rule, path, message }`. They never fail a call: read them after
  every save.
- A definition and a dry-run context travel as JSON objects inside the call's `body`. When the user has one as YAML, convert
  it yourself; to hand them a file to keep, return the YAML or the JSON as text.
- A call that misses a path parameter says which one, and a filter the operation does not declare is left out and reported
  back. `np_describe {entity: "<entity>", include_body_schema: true}` gives the parameters and the body an operation takes.

## What to read before what

Read the file when its condition holds, before you act: `np_skill_read {name: "np-checklist", path: "<file>"}`.

| Before you | Read |
|---|---|
| Explain what a specification, version, run or event is, or which entity a field belongs to | `docs/concepts/model.md` |
| Decide between policies and a checklist, handle a deployment group or composite run, or choose `on_checklist_fail` or `execution_trigger` | `docs/concepts/modes.md` |
| Write or change a definition: item types, `behavior`, override, `applies_when`, per-deployment items, visibility, `output` and `x-display` | `docs/concepts/item-types.md` |
| Choose between derived aggregation and a custom `expression`, or explain an `outcome_reason` | `docs/concepts/aggregation.md` |
| Give a manual item `inputs` or `validations`, restrict who may answer, or use an external validation | `docs/concepts/inputs-and-validations.md` |
| Write, review or debug the HTTP endpoint or workflow behind an `external` item or an external validation, or choose the `inputs` it is sent | `docs/concepts/external-dispatch.md` |
| Tell a person which role they need, or meet a `403` | `docs/concepts/permissions.md` |
| Create, update, validate, dry-run or delete a specification, or name items | `docs/operations/specifications-crud.md` |
| Link or unlink a specification, or find which actions use a version | `docs/operations/action-association.md` |
| Read a run, its events or an item's logs, or explain a field of the run read | `docs/operations/runs-inspection.md` |
| Approve, reject, withdraw or override an item, or check whether someone can | `docs/operations/manual-approvals.md` |
| Say what a request waits on, ask for manual review, start, cancel or deny, or explain `expired` | `docs/operations/request-lifecycle.md` |
| Diagnose an error or a request that is stuck | `docs/operations/troubleshooting.md` |

## Examples

### 1. Author, check and create a specification

The definition, drafted as YAML for the user to read. It is sent as the JSON object `definition`:

```yaml
items:
  - id: coverage_gate
    type: condition
    behavior: gate
    severity: major
    title: Coverage above 80%
    query:
      "build.metadata.coverage.lines.percent": { "$gt": 80 }

  - id: security_signoff
    type: manual
    behavior: gate
    title: Security team sign-off
    description: Required for releases that touch authentication or personal data.
    require_comment: true

  - id: cab_override
    type: manual
    behavior: override
    title: CAB emergency override
    description: Use only when a blocking gate is misconfigured and a release must ship now.
    validations:
      - id: four_eyes
        message: Someone other than the requester must confirm.
        rule:
          "actor.user_id": { "$ne": "$approval.requested_by" }

  - id: snyk_report
    type: external
    behavior: informational
    title: Snyk report
    external:
      kind: snyk-report
      trigger: auto
      inputs:
        release_id: "{{ context.release.id }}"
```

1. Validate: `needs CLI: validating a definition without saving it` — no tool does it yet. In its place, check
   the draft against rules 8 to 10 and `docs/concepts/item-types.md`, and run the name check and the title check of
   `docs/operations/specifications-crud.md`.
2. Create, after the user's OK:

```
np_create {entity: "approval/checklist/specification", body: {
  nrn: "organization=1:account=2:namespace=3",
  name: "Production deploy gate",
  description: "Coverage, security sign-off and a CAB override.",
  definition: {items: [ /* the four items above, as JSON */ ]}
}}
```

The create answers with the new `id` (`spec_…`; specifications created before the rename keep `tmpl_…` ids, and both are opaque) and its `warnings[]`. A definition that fails validation answers `422` and stores nothing. Fix every warning, with an update, before you link.

### 2. Link it, then dry-run

```
np_create {entity: "approval/action/checklist_specification", params: {action_id: 2001},
           body: {checklist_specification_id: "spec_0000000000000001"}}

np_create {entity: "approval/dry-run", body: {
  nrn: "organization=1:account=2:namespace=3",
  action: "deployment:create",
  approval_mode: "checklist",
  context: {build: {metadata: {coverage: {lines: {percent: 76}}}}, release: {id: "rel_1"}}
}}
```

A dry run has no specification id: the API matches the action by NRN, action and dimensions, and the entity when one is sent (`dimensions: {"environment": "production"}`
when the action is defined for them) and reads the specification through its link. Send `approval_mode: "checklist"` (without
one the API takes `auto`), so an action with no linked specification answers `400` "The requested approval_mode='checklist' could not be
honoured". Only `auto` or `policy` answer a "no checklist" preview. Linking changes the live gate for every new
request on that action: link only to an action nothing triggers yet, or with the user's OK (rule 19). The preview returns
`preview.items[]` with each item's `predicted_status`, and `preview.aggregate_prediction`. A `409` on the link means the
action still has policies (rule 4). A dry run creates nothing, but it is an `np_create`: it goes through only if this
connection's token allows it.

### 3. Find the failed runs and read why

1. `np_list {entity: "approval", filters: {nrn: "organization=1:account=2:namespace=3", status: "pending"}}`. From the result,
   keep the rows whose `mode` is `checklist` and whose `checklist.final_outcome` is `fail`, and take `id`, `created_at`,
   `checklist.waiting_on` and `checklist.final_outcome`.
2. `np_list {entity: "approval/checklist", params: {id: 1001}}`. From the result, take `aggregate_status`, `final_outcome`,
   `outcome_reason`, `waiting_on` and, for each entry of `items[]` with `status: "failed"` and `behavior: "gate"`, its `id`,
   `title` and `state.details.query`.
3. The events of the run (types `item.status_changed`, `aggregation.evaluated`) and the logs of an item (`coverage_gate`,
   level `error`): `needs CLI: reading a run's events and an item's logs` — no tool reads them yet. What step 2 took from
   the run is what there is to read: each item's `status`, `message` and `state`.

### 4. Answer a manual item

1. Which items can this caller answer now? `np_list {entity: "approval/checklist", params: {id: 1001}}`; from the result,
   take the `id` and `title` of every entry of `items[]` whose `actionable_by_me` is `true`.
2. Approve: `needs CLI: answering a manual item` — no tool does it yet: the reviewer answers `security_signoff` in the
   runner of the nullplatform UI. An approve leaves the item `passed`, with the reviewer's comment as its `message`
   ("Threat model reviewed, no change to the authentication surface.").
3. Take an answer back while the run is open: a withdrawal, also the reviewer's to make, returns the item to `pending` and
   records its `reason` ("Answered the wrong request.") in the event trail.

A reject leaves the item `failed`, with a `message` too when the item has `require_comment`. An item with `inputs` takes them as
form values (`ticket`: `CHG-0042`) on approve. A refused answer is a `422` that lists the failing rules in `errors[]`:
`docs/operations/manual-approvals.md`.

### 5. A run failed and the request waits

With `on_checklist_fail: pending`, a failed run leaves the request `pending` and notifies nobody. The requester decides.
Read where it stands: `np_list {entity: "approval/checklist", params: {id: 1001}}`; from the result, take `outcome_reason`,
`waiting_on` and `available_actions`.

- Fix the cause and redeploy: the new request evaluates the checklist again. Cancel the stuck one:
  `np_create {entity: "approval/cancel", id: 1001, body: {}}`.
- Or hand it to reviewers: `needs CLI: asking for manual review` — no tool does it yet: the requester asks for it in the
  nullplatform UI, with an optional reason ("The coverage gate is a known false positive.").

Both change a real request: ask the user first. The rest of what follows a run is in `docs/operations/request-lifecycle.md`.

## Related skills

- `np-api`: the API's entities and how to find an operation and its body (`np_describe`); authentication is the server's (`np_auth_status`).
- `np-lake`: analytical SQL over approval requests and runs, for reports across many requests (`np_lake_query`).
- `np-investigation-diagnostic`: what is wrong with a deployment, scope or service when no approval is holding it.
- `np-developer-actions`: the deployments and scopes whose events create the approval requests a run evaluates, and their approvals in policy mode.
- `np-rules`: the IaC rule rule 2 points to.
