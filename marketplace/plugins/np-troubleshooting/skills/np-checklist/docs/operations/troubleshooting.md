# Troubleshooting

Symptom, cause, fix. Each row points to the file that owns the fact; read it before you act on the row.

An error body from this API carries `type`, `status`, `title`, `detail` (often `null`) and `message`, often with an `id`; a
`422` adds `errors[]`.
Match on the status and the title: a business error carries no `code`. The `403` of a missing permission is the one that
does, the generic `code: "forbidden"`, with the title "Insufficient permission".

A `403` titled "Insufficient permission" is a role or an NRN question: `docs/concepts/permissions.md`.
The other `403`s are in the tables below.
Check the session behind this connection with `np_auth_status`.

## The tools

| What you see | Cause | Fix |
|---|---|---|
| A tool reports an authentication problem | The server has no usable session for this connection | `np_auth_status`, and relay its hint to the user: you cannot log in for them |
| A write (`np_create`, `np_patch`, `np_delete`) is refused as not allowed | This connection's token does not allow it | Tell the user and give them the call and the body you would have sent. Reads are unaffected |
| A call answers that a path parameter is missing | A nested entity takes its ids in `params`: `{action_id}` for the link, `{id}` for the run read | `np_describe {entity: "<entity>"}` lists them |
| `np_list {entity: "approval"}` reports `mode` or `limit` as ignored | The public API does not declare them for this list (`needs CLI`) | Keep the rows whose `mode` is `checklist`; narrow with `status`, `entity_name`, `entity_action`, `approval_action_id` or `dimensions` |
| A call answers an API error, a `status` of 400 or more with a `title` | An API error | Read the row for that status in this file, or in the owner's error table |
| A step says `needs CLI` | No tool does it yet: validate, the events, the item logs, the answer to an item, ask for manual review, `can_execute` | Do what the step says in its place: read the run, or tell the user what to do in the nullplatform UI. Never present the step as done |
| A `status` sent in an update of a specification changes nothing | An update takes no `status` | Retire a version with `np_delete {entity: "approval/checklist/specification", id}` |

## Saving a specification

A validation without saving returns the rules structured (`errors[]` of `{ rule, path, message }`), and it is `needs CLI`. A create or an update that
fails answers `422` ("Checklist specification validation failed") with the same entries as JSON text in `detail`, so read
them there. The rules by item type: `docs/concepts/item-types.md`. The flow:
`docs/operations/specifications-crud.md`.

| What you see | Cause | Fix |
|---|---|---|
| `400` "Illegal NRN string" | The NRN is not `<type>=<id>` pairs joined by single colons; a double colon is refused before any validation | `organization=1:account=2:namespace=3` |
| `422` on create or update, and the stored specification is unchanged | The definition failed validation. Nothing was stored | Read the rules in `detail` (JSON text); a validation without saving gives them structured (`needs CLI`) |
| `400` "A checklist specification with the same nrn/name/version already exists" on create | That name is held at that NRN, by a live or a deleted specification | Pick another name, or update the existing one |
| `external.kind.required`, or `external.url` / `external.channel` / `external.method` refused | An `external` item (or an external validation) needs `external.kind`, and the dispatch address keys are not part of the contract | `external: { kind: <kind>, trigger: auto }`: `docs/concepts/item-types.md` |
| `condition.expression.removed`, `condition.evaluator.removed` or `condition.mode.removed` | The item uses a removed expression dialect | Write a mongo-like `query` object |
| `condition.query.required` or `condition.query.type` | A `condition` has no `query`, or it is not a non-empty object | Add one |
| `condition.query.context_rooted_path`, `item.applies_when.context_rooted_path` or `validation.rule.context_rooted_path` | A path starts with `context.` | Drop the prefix: `build.metadata.coverage`. Keep `{{ context.* }}` in `external.inputs` |
| `item.id.reserved` | An item id is `and`, `or`, `not`, `true` or `false` | Rename it (`item_or`). `nor` is free |
| `item.severity.invalid` | `severity` is not `critical`, `major`, `minor` or `info` | Use one of them |
| `execution_trigger.invalid` | `definition.execution_trigger` is not `explicit`, `automatic_approval` or `any_approval` | Fix it or drop the key: `docs/concepts/modes.md` |
| `item.visibility.needs_user`, `.override`, `.unsafe_ancestor`, `.custom_expression` or `.invalid` | The definition hides an item the runner has to show, or `visibility` is not `visible` or `hidden` | Make the item visible or move it out of the hidden group. The rule table is in `docs/concepts/item-types.md`, "Visibility" |
| `group.aggregation.any_with_override` | An `override` sits inside a group with `aggregation: any` | Declare the override at the top level |
| `item.applies_when.ref.output.on_for_each` or `item.validations.ref.output.on_for_each` | The item reads the `output` of an item that declares `for_each`, without declaring the same `for_each` | Declare `for_each: deployments` on the reader too, or read `run.items.<x>.status`: `docs/concepts/item-types.md`, "Reading another item from a child" |
| Saved, with `warnings[]` | A warning never blocks. `<scope>.unknown_key` is a typo that stored and changed nothing: the key is read by nothing | Fix every warning before you link: `docs/operations/specifications-crud.md`, "Warnings" |
| `item.applies_when.ref.status.vacuous_level` (warning) | An `applies_when` reads the `status` of a level whose children are all `informational`: it waits for them, then reads `passed` whatever they returned | Make the level a `gate`, or reference one of its children |
| `group.visibility.all_children_hidden` (warning) | A visible group whose children are all hidden | Hide the group too, or show a child |
| Saved, and the action's runs did not change | A new version has a new id and the action keeps the one it holds | Link the returned id: `docs/operations/action-association.md` |

## Linking and creating the request

| What you see | Cause | Fix |
|---|---|---|
| `409` "Approval action already has policies; cannot also assign a checklist specification" | The action still has live policies | Not an operation of this skill: `docs/concepts/modes.md`, "One action, one mode" |
| `404` "Checklist specification not found" on a read or a link | The id is wrong, or the version is deleted | `np_list {entity: "approval/checklist/specification", filters: {nrn: "<nrn>", status: "deleted"}}`; read `version` and `created_at`, never the id order |
| `400` "The checklist specification ID is not valid" on the list of specifications | The list reuses this error when `nrn` is missing | Send `nrn` in `filters` |
| `409` "Checklist specification is in use by one or more approval actions" on the delete of a specification | An action still links that version | Unlink it or link another version: `docs/operations/action-association.md`, "Which actions use a version" |
| `400` "The requested approval_mode='checklist' could not be honoured" | The request asked for `approval_mode: checklist` and no checklist applies: the action links no specification, or a deployment group's children are gated by no checklist action or by a checklist mixed with policies or a person | Link a specification to the action (for a group, to the actions of all its deployments, none of them on policies), or send `auto` |
| `400` "There is not a action for the given parameters" on creating a request | No approval action matches the request's NRN, entity, action and dimensions. A deployment group with no action of its own takes its gate from its children, and gets the same title when a checklist child has lost its action | Check the action's `nrn`, `action` and `dimensions` with `np_read {entity: "approval/action", id}` |
| `400` "The requested approval_mode is not accepted when creating an approval request" | `approval_mode` on create is `auto` or `checklist`. `policy` is refused | `docs/concepts/modes.md`, "`approval_mode` on create" |
| `400` "The deployment group has no approval requests for its deployments; ..." | A deployment group was created before the approvals of its deployments | Create the deployments' approvals first. A dry run answers with `auto` or `policy` (no checklist); with `checklist` it answers `400` ("could not be honoured") |
| The dry run answers `400` ("could not be honoured") | The dry run was sent with `approval_mode: "checklist"` (the API's own default is `auto`), and either no action matches `nrn`, `action` and `dimensions` (and `entity` when you send it), or the action has no linked specification. A dry run reads the specification through the action's link | Link first, then dry-run: `docs/operations/specifications-crud.md`, "Dry-run" |

## Reading a run

The read: `docs/operations/runs-inspection.md`.

| What you see | Cause | Fix |
|---|---|---|
| Looking an item up in a per-id map of the run finds nothing | The run read has `items[]`, each with `status` and `state`, not a map keyed by id | From the run read, take `id` and `status` of every entry of `items[]` |
| `404` "Checklist run not found" from the run read or the event and log reads | The request exists and has no checklist run: it is `policy` or `manual` mode | `np_read {entity: "approval", id}` and read `mode` |
| `np_list {entity: "approval", filters: {status: "pending"}}` returns rows that read `expired` | The filter matches the stored status, and `status` reads `expired` for any stored status once `expires_at` has passed, executed requests included | Read `status` per row. On a `cancelled` or `expired` request, `execution_status` does not tell whether the action ran: check the entity's own state. Sort by `created_at`, the list has no order |
| A read of the events with a page size of 100 shows only old events | Events come back oldest first, so a page takes the first ones | Page forward from the last `sequence_number` received (`needs CLI`: `docs/operations/runs-inspection.md`, "Events") |
| A read of an item's logs answers an error, or an empty list for an item you can see | The id is not an item of the run. A composite run refuses it unless it carries its `s<n>__` prefix; any other run answers an empty list | Take it from `items[].id` of the run read |
| An item is missing from the runner, or `items_summary.total` counts fewer items than the run has | The item (or a group above it) is `hidden` and neither decides nor holds the run. It is still evaluated | From the run read, take `id` and `status` of every entry of `items[]` whose `visibility` is `hidden`; `docs/concepts/item-types.md`, "Visibility" |
| `condition` item `failed` with `message: evaluation_error: ...` and `state.details.reason: "exception"` | The query threw: a missing context key, a bad type, an invalid operator | Compare `state.details.error` with `context_snapshot`; fix the query or the upstream context |
| Every gate fails on every request and `state.details.query` looks reasonable | The query paths do not line up with the context the run evaluated | Compare the query paths with the keys of `context_snapshot`: no `context.` root, and `scope` on `scope:write` is the scope as the request would leave it |
| `outcome_reason` starts with `aggregation_parse_error` | The aggregation expression did not parse, usually an item id that is a reserved word | `np_read {entity: "approval/checklist/specification", id}` and read `derived_expression`; rename the item; save a new version and link it |
| Run `resolved` as `fail`, and you expected `approve_with_override` | No override could carry it: it is nested in a group, a custom `aggregation.expression` ignores overrides, or nobody approved it while the run was `pending_override` | From the run read, take `aggregate_status` and `outcome_reason`; `docs/concepts/item-types.md` "`override`" and `docs/concepts/aggregation.md`, "Outcomes" |
| Run `pending_items` for long | An `external` item waits for its result | The item's logs at level `info` for the dispatch, then the events of type `item.callback_received` (both `needs CLI`: `docs/operations/runs-inspection.md`). If the request reads `expired` and the run is open, see "After the run" |
| Item `validating` for long | An external validation has not called back. Nothing times it out | "Diagnose an item stuck `validating`", below |
| The specification you edited changed nothing for a run | A run keeps the specification and context it started with | Compare the run's `specification_snapshot` with the live specification |

## Answering an item

How to answer, and every status: `docs/operations/manual-approvals.md` (its error table is the full list). The answer itself
is `needs CLI: answering a manual item` (no tool does it yet: the reviewer answers in the runner of the nullplatform UI), so
these are what the reviewer's answer gets back.

| What you see | Cause | Fix |
|---|---|---|
| `422` "One or more item validations failed" | A validation refused the answer. Nothing was written. `errors[]` has one `{ validation_id, message }` per failure | Read `errors[]`. `comment.required`: add a `message`. `input.<field>.*`: fix `inputs`. Otherwise the caller fails that rule (four-eyes, a role, `actor.can_approve`) |
| The same `422` on a reject (`status: failed`) | A reject still runs the validations that read the actor, and sees empty `inputs`. A rule that mixes the actor and the form fails on a reject | Someone who passes the actor rules answers. Split a mixed rule into an actor rule and a content rule: `docs/concepts/inputs-and-validations.md` |
| `422` on a four-eyes item, answered by the requester | The rule is `actor.user_id` `$ne` `"$approval.requested_by"`. The requester is the one it refuses | Ask another reader. Written as `$approval.requested_by.id` it resolves to nothing and refuses everyone |
| `422` whose message ends "(whether you can approve this request couldn't be checked: try again)" | A rule reads `actor.can_approve` and the check failed | Answer again |
| `403` "A person answers manual items with passed or failed, or withdraws a decided answer with pending" | The item is not `manual`, or the status sent is not `passed`, `failed` or `pending` | Not a role problem. To get past a failed check, answer an `override` item |
| `403` "Insufficient permission" (`code: "forbidden"`) | The caller cannot read the request, or the NRN is not in their grant. An unknown approval answers the same | `docs/concepts/permissions.md` |
| `409` "The item has external validations in progress" | An external validation of the item is running | Wait for its callback |
| `409` "The validation result belongs to an earlier dispatch…" on a validation callback | The item was answered again after the dispatch | Final: do not retry |
| `400` "Approval is no longer pending of reply" on an answer or a withdrawal | The run is resolved, or that item's entry in a group already failed and closed | Nothing to answer. Read the run |
| `400` "The requested item state transition is not allowed" | The id is a group (an authored `group`, an item that declares `for_each`, or an item that runs once per deployment), or the item is `skipped`, `cancelled` or `timed_out` | From the run read, take `type`, `fan_out` and `children` of the entry of `items[]` with that id. Answer each child by its id (`<id>__501`): `docs/operations/manual-approvals.md`, "Each child of a fan-out" |
| `400` "The checklist specification ID is not valid" on an answer | The run holds no item with that id. On a composite run an id with no `s<n>__` prefix is refused | Take the id from `items[].id` |
| `400` "The item is waiting on other items" | The item waits on other items | Answer after they finish |
| `400` "The item is not in a retryable state" on a manual item | A manual answer is corrected or withdrawn with another answer | Withdraw it (`status: pending`), or answer again |
| `400` "The item reads a single deployment on a deployment group run and this run cannot resolve it…" | On a deployment group run, the item reads one deployment and the run cannot resolve it. See below | A new run of the group evaluates it again |
| `404` "Checklist run not found" | The request has no checklist run | Read `mode` |

An item born `failed` with `message: needs_for_each` on a group run, or a dry-run item `predicted_status: failed` with that
message: the context names a `deployment_group` without `deployments[]`. Read `state.details.markdown`. A gate in that state
sends the run to the fail path. In a dry run, add `deployments[]` to the `context`, one entry per deployment with its
`scope`. In a run, nothing moves it: a new run does.
Leave the specification as it is: `docs/concepts/item-types.md`, "An item born `needs_for_each`".

## After the run

The lifecycle: `docs/operations/request-lifecycle.md`.

| What you see | Cause | Fix |
|---|---|---|
| Run `approve` (request `auto_approved`) or the request is `approved`, but `execution_status` stays `pending` and the action did not start | Nothing is broken: this approval does not start the action on its own | From the run read, take `execution`: `on_approval: wait`, and why in `trigger` and `automatic_run`. `np_create {entity: "approval/execute", id, body: {}}` starts it, with the user's OK |
| Run `fail`, request `pending`, and nobody is notified | `on_checklist_fail` is `pending`: the resumable fail waits for the requester | Fix the cause and redeploy, cancel, or ask for manual review (`needs CLI`; it notifies reviewers: ask the user first) |
| `400` "The approval action does not have a manual fallback" | The action's `on_checklist_fail` is `deny`. On a composite run, an entry with `deny` is still open | On a composite run, wait for that open entry to finish: `action_config.specifications[]` says which entries are `deny`. Otherwise read `action_config`; fix the cause and redeploy |
| `403` "Only the original requester can perform this action" on asking for manual review | The caller is neither the requester nor a user allowed to make the request | Ask the requester |
| `400` "Approval is no longer pending of reply" on asking for manual review | The run already resolved another way, or the request is no longer pending | Read `status` and the run |
| `400` "Approvals in checklist mode are resolved by their checklist, not by a direct approve or deny" | A direct approve or deny while the checklist decides. Only a run in manual review takes a reply | Answer the items. `accepts_reply` says when a reply counts |
| `400` "Approving or denying an approval in checklist mode requires an approver who is not the requester" | The requester tried to decide the manual review of their own request | Another reviewer decides |
| `np_create {entity: "approval/execute", id, body: {}}` answers `400` ("The approval request cannot be executed") | The request is not approved (one past its reply deadline reads `expired`), its execute window closed, or it already ran with no callback and no execute window. A repeat on a request with a callback answers `200` and does nothing; with a window and no callback it answers `200` again. The body gives no reason | `can_execute` says which (`needs CLI`: no tool asks it yet); in its place, read the request's `status` and `execution_status` |
| `np_create {entity: "approval/cancel", id, body: {}}` answers `400` | The request is expired, or outside the cases a cancel accepts | `docs/operations/request-lifecycle.md`, "Cancel and deny" |
| A request reads `expired`, the run is still open, and the deployment or scope that waits on it is still parked | `status` reads `expired` for any stored status once `expires_at` has passed. Do not assume the expiry released or cancelled what waits on it | Check the entity and tell the user. Nothing in this skill releases it: `docs/operations/request-lifecycle.md`, "Expiry" |
| `execution_status: expired` after approval | The action's execute window closed. The run's outcome stays `approve` | `docs/operations/request-lifecycle.md`, "The execute window" |

## Deployment groups

The rules: `docs/concepts/modes.md`, "Deployment groups". The read: `docs/operations/runs-inspection.md`, "Composite runs".

| What you see | Cause | Fix |
|---|---|---|
| A group request in checklist mode with `specification_id: null`, `approval_action_id: null` and `specification_snapshot.specifications[]` | Nothing is broken: a composite run, one entry per checklist action | Read each entry |
| An operation on an item, a log read or an answer, refused on a composite run | The id is the specification's own (`coverage_gate`), not the run's | Use the prefixed id from `items[].id` (`s2__coverage_gate`) |
| A composite run stays `pending_items` though one entry has `failed` | The failed entry (`manual` or `pending`) closed and the run waits for the others. It fails when they finish, with the strictest fail path | Read each entry's `aggregate_status` and `final_outcome` in `specification_snapshot.specifications[]` |
| A retry refused on a composite run | The item belongs to an entry that closed and takes no retry while the run waits | Cancel and redeploy, or wait for the run to resolve |
| An entry, or a whole group run, is born failed | A child deployment's own approval was `denied` or `auto_denied` when the group was created | Read the child's approval; fix the cause and redeploy the group |
| A group has no run, each checklist child has its own, and the group cannot be approved | The group mixes checklist actions with policies (not supported) or with an action that asks a person | Make the group's scopes use one mode. Approving the group answers `400` ("The aggregated requests of this approval are gated by a checklist; this approval cannot be approved or denied directly…") until every child allows it, and denying it is refused while a checklist child's run is open; cancelling ends it |
| An external validation or an `external` item that passes on a single deployment refuses or fails on a deployment group | The system behind it reads a field that a group's dispatch does not carry (`deployment_dimensions`, `metadata`, `details.scope`), or compares `item_id` with its `s<n>__` prefix or its `__<deployment id>` suffix | Read every environment from `details.deployments[]`, and compare the id without them: `docs/concepts/external-dispatch.md` |
| An answer on a fan-out's id | See "Answering an item", "The requested item state transition is not allowed" | Answer each child |

## Diagnose a "stuck" run

1. Where it stands, and who it waits on: `np_list {entity: "approval/checklist", params: {id: 1001}}`. From the result, take
   `aggregate_status`, `final_outcome`, `outcome_reason`, `waiting_on`, `available_actions` and `execution`.
2. The open items: from the same result, take `id`, `type`, `status` and `actionable_by_me` of every entry of `items[]`
   whose `status` is `pending`, `in_progress` or `validating`.
3. For an external item, its logs, then the run's events (oldest first, so the latest are on the last page):
   `needs CLI: reading an item's logs and a run's events` — no tool reads them yet. In their place, read the item's `status`,
   `sub_status`, `message` and `state` in the result of step 1 (`docs/operations/runs-inspection.md`, "Events" and "Item logs").

`waiting_on` says whose move it is: `docs/operations/request-lifecycle.md`.

## Diagnose an item stuck `validating`

An answer to a manual item whose validation is external leaves the item `validating` until the validation's callback arrives.
The skill reads; the workflow resolves.

1. Read the item: `np_list {entity: "approval/checklist", params: {id: 1001}}`; from the result, take `id`,
   `state.pending_status` and `validation_states` of every entry of `items[]` whose `status` is `validating`.
   `validation_states[].status` `dispatched` means the notification went out; `dispatch_failed` means it did not, and the item
   went back to `pending` with `failed_attempt`.
2. If it was dispatched, check that a workflow listens for the notification action `checklist:item:validation_dispatched` with
   that validation's `kind` (an external item's dispatch is a different action, `checklist:item:dispatched`, closed by a different
   call). No subscription means no callback will come.
3. Read the run's events and the item's logs for the dispatch and for any callback (both `needs CLI`:
   `docs/operations/runs-inspection.md`).
4. While it is `validating`, answering the item answers `409`. The way out is the workflow resolving the validation with the
   plugin `np-checklist-validation-resolve`, or the user cancelling the request. Which fields an item carries and how the
   callback works: `docs/concepts/inputs-and-validations.md`, "External validations".
   Without a callback the item stays `validating`. A request that reads `expired` does not close it, and what waits on the request may
   still be waiting: check the entity and tell the user (`docs/operations/request-lifecycle.md`, "Expiry").

## Diagnose "the specification behaves differently"

1. A run uses the snapshot it started with. Editing the specification never changes a run in flight.
2. Compare the live definition with the run's snapshot: `definition` of
   `np_read {entity: "approval/checklist/specification", id: "spec_0000000000000001"}` against
   `specification_snapshot.definition` of `np_list {entity: "approval/checklist", params: {id: 1001}}`.

   A composite run has no single specification: compare each entry's `specification {id, version}` from
   `specification_snapshot.specifications[]` with its own live specification, and read the entry's items in the flat view
   (`docs/operations/runs-inspection.md`, "Composite runs").
3. Dry-run the action: it evaluates the version the action holds now, against the context you give it
   (`docs/operations/specifications-crud.md`, "Dry-run"). Take the context from the
   run: `context_snapshot` of the run read. On a composite run, dry-run each entry's action
   (`specification_snapshot.specifications[].action_id` names it; send its `dimensions` when it has any) against that context with `deployments`
   filtered to the entry's `deployment_ids`. A group gated by its children's actions dry-runs with `entity: "deployment_group"` and
   `entity_id`; without the id no action matches. A dry run that hits `needs_for_each` is fixed by adding `deployments[]` to the context.

## Large reads

`specification_snapshot` and `context_snapshot` can be large and the run read returns them whole. From the result, take only
the part you need. The list of requests returns each request with its `checklist` summary, never the run's items or snapshots. For reports across many requests, use `np-lake` (`np_lake_query`).
