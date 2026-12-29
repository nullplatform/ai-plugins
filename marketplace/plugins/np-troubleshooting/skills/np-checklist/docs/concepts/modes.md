# Modes, deployment groups and what a run does

Read this when a request must be evaluated by policies or by a checklist, when it is a deployment group, and before setting
`on_checklist_fail` or `execution_trigger` on a specification or an action.

Checklists are in early release and may not be enabled for every organization yet. A user who wants them on reaches out to
the nullplatform team.

## The three modes

Every new approval request records the `mode` it was evaluated under:

| `mode` | The request was evaluated by |
|---|---|
| `checklist` | A checklist run: its action links a specification, or it is a deployment group gated by checklist actions |
| `policy` | The policy engine: its action has live policies (a group counts when any of its deployments' actions has) |
| `manual` | Nothing automated: no policies and no checklist, so a person decides |

- `mode` records how the request was evaluated, not who decided it. A policy request sent to a person stays `policy`.
- Rows stored before every request recorded a mode keep `mode: null`.
- The API can filter the list of requests by `mode`: `policy`, `checklist` or `manual`. Any other value is ignored, and the list comes back
  unfiltered. `np_list {entity: "approval"}` does not send `mode` (`needs CLI`): keep the rows by their `mode` field.
- Read `mode` as the field. A request that is not `checklist` is not necessarily `policy`.

## One action, one mode

An approval action runs on a checklist **or** on policies, never both.

- Linking a specification to an action that still has policies fails with `409`.
- Attaching a policy to an action that has a specification fails with `409`.
- The link itself: `docs/operations/action-association.md`.

Moving an action from policies to a checklist is not an API operation of this skill. For an action managed with Terraform,
follow the provider's guide:
`https://registry.terraform.io/providers/nullplatform/nullplatform/latest/docs/guides/migrate-approval-policies-to-checklist`.
Otherwise reach out to the nullplatform team.

## How the backend picks a mode

When an approval request is created, the backend resolves the approval action for its NRN, entity, action and dimensions, and
then:

1. The action links a specification: the request is `checklist`. The backend creates a run that snapshots the specification
   (the version the action points at) and the evaluation context.
2. Otherwise the action has live policies: the request is `policy`, evaluated as before.
3. Otherwise the request is `manual`.

A specification link names one specification id. Publishing a new version changes nothing for the action until it is pointed
at the new id; runs already created keep the version they started with.

### `approval_mode` on create

A caller may add `approval_mode` to the request it sends when an approval request is created. It is an assertion, never an
override of the action's checklist:

- `auto`, or no value: the default above.
- `checklist`: the request must run on a checklist. When the matched action links no specification, or a deployment group has no
  checklist action of its own and its children are gated by no checklist action or by a checklist mixed with policies or a person, it
  fails with `400` and the title "The requested approval_mode='checklist' could not be
  honoured". A request for anything but a group that matches no action fails earlier, whatever the mode: `400` "There is not
  a action for the given parameters".
- Anything else, `policy` included: `400` "The requested approval_mode is not accepted when creating an approval request".

A dry run takes `auto`, `checklist` or `policy`, because a preview creates nothing. With `checklist`, an action with no
linked specification, or no action matching the NRN, action and dimensions (and the entity when one is sent), answers `400` "The requested
approval_mode='checklist' could not be honoured". Only `auto`
or `policy` answer a "no checklist" preview.

A request in checklist mode takes no direct approve or deny while its checklist decides: the call answers `400` "Approvals in
checklist mode are resolved by their checklist, not by a direct approve or deny". The exception is a run that went to manual review: see "Choose what a failed run does".

## Deployment groups

A deployment group is one approval request, gated by its own `deployment_group` action when it has one (below). When the
group matches no action of its own, the backend reads the latest approval request of each deployment and gates the group by the action of each:

| The gated deployments of the group | The group's run |
|---|---|
| All share one checklist action | A regular run of that action. The request carries it as its action |
| Gated by different checklist actions | **One composite run**, with one **entry** per action |
| Some by a checklist action, others by policies or by a person | **No run**: see "A group that mixes a checklist with policies or a person" |
| None gated by a checklist | No checklist run: the group follows its deployments' policies, or goes to a person when none has policies (`mode: manual`) |

Other rules of a group:

- A group with a `deployment_group` action of its own that links a specification is gated by that action alone; its
  deployments' actions are not read. A group whose own action links no specification is still evaluated through the
  policies of its deployments' actions.
- A group whose deployments have no approval request at all is refused with `400` and a title that starts "The deployment
  group has no approval requests for its deployments": create the deployments' approvals first. A dry run does not refuse it: with `auto` or `policy` it previews no checklist;
  with `checklist`, the mode this skill sends, it answers `400` ("could not be honoured").
- A run covers only the deployments a checklist action gates. With one action, the run's `deployments` and
  `deployment_group.deployments` list only those, and `deployment_group.deployments_amount` counts them; the request still
  lists the whole group. A deployment whose scope has no approval action is not evaluated, and an item that runs once per
  deployment makes no child for it.
- A child whose own approval was `denied` or `auto_denied` when the group is created makes its gate start failed (`cancelled`
  and `expired` children do not). A group with one action gets a run born `resolved` with `final_outcome: fail` and
  `outcome_reason: child_denied`: its items are closed and nothing is dispatched. In a composite run only that entry starts
  failed.
- Items reach their deployment as described in "One item per deployment" in `docs/concepts/item-types.md`.

### The composite run

An **entry** is an action, its specification and the deployments that action gates. Two actions pointing at the same
specification are two entries. Each entry is evaluated as its own checklist over its own deployments: an item that reads
`deployments` sees only its entry's, and every reference between items (aggregation, `applies_when`, `show_results_of`,
validation rules) resolves inside the entry.

A composite run reads as one flat run with these differences from a regular one:

- `specification_id` is `null`, and so are `specification_snapshot.id`, `.name` and `.version`.
- `specification_snapshot.specifications[]` lists the entries: `id` (`s1`, `s2`, …), `action_id`,
  `specification {id, name, version}`, `deployment_ids`, `label`, and the entry's own `aggregate_status`, `final_outcome` and
  `outcome_reason`.
- Every item id carries the entry prefix `s<n>__` at every depth, in the run read, events, logs and every operation on an item
  (`s1__security_signoff`; a child of a per-deployment item is `s1__security_signoff__501`). An id with no prefix, or with an
  unknown one, is refused with `400` "The checklist specification ID is not valid". An external system receives the prefixed
  id too, and how it compares it is in `docs/concepts/external-dispatch.md`, "The item id".
- `action_config.on_checklist_fail` is the effective one across the entries, and `action_config.specifications[]` lists each
  entry's.
- `execution.trigger` is the strictest of the entries (`explicit`, then `automatic_approval`, then `any_approval`).

How the entries combine:

- An entry that fails with `on_checklist_fail: deny` fails the whole run at once. Every open item of every entry is closed, the
  request is denied and no deployment starts.
- An entry that fails with `manual` or `pending` closes: its open items are closed and it takes no retry while the run waits.
  When every entry has finished, the run fails with the strictest fail path among the entries that **failed**: `deny`, then
  `manual`, then `pending`.
- While an entry with `deny` is still open, asking for manual review is refused with `400` and `available_actions` does not
  offer it: its gate could still deny the request. Wait for that entry to finish, then ask. The effective
  `on_checklist_fail` while the run is open is the strictest among the entries that failed or are still open.
- All entries approved: the run approves, with `approve_with_override` when any entry needed an override.
- The run expires on the shortest `time_to_reply` among the entries' actions.

Reading the run and the entries' fields: `docs/operations/runs-inspection.md`.

**Previewing a group.** A group with an action of its own previews as that action. One gated by its children's actions needs
`entity` `deployment_group` and its `entity_id`, which is how the API finds the children; without the id no action matches. It follows the same shape rule as a real group: one checklist action previews as that action, two or more as the
composite run (no single action, `action_config.specifications[]`, entry-prefixed item ids in `preview.items[]`), and policies
only, nothing, or a mix have no checklist to preview: with `auto` or `policy` the answer is the "no checklist" one, and with
`checklist` (the mode this skill sends) it is `400` "could not be honoured". Under `policy` no group previews a checklist. A
checklist child whose action is gone fails the preview with `400` "There is not a action for the given parameters", as the
create does. For a composite run, a `context` that carries `deployments[]` is used as
sent, and otherwise the group's own is built. Any other checklist preview uses a `context` you send as sent, except that a
group gated by one checklist action cuts its `deployments[]` to the deployments that action gates. A policy preview ignores a
sent `context` and builds one from the entity, so it needs `entity_id`. Include `deployments[]` (each with its
`scope`) when an item fans out per deployment. To see what an entry's action would decide now, dry-run the action (`specification_snapshot.specifications[].action_id`)
against the run's `context_snapshot` with `deployments` cut down to the entry's `deployment_ids`. The call and its body:
`docs/operations/specifications-crud.md`.

### A group that mixes a checklist with policies or a person

An action with neither a specification nor policies asks a person, in a group as for a deployment on its own. A group with
checklist deployments and others gated by policies (not supported) or by a person gets no checklist run: each checklist
deployment evaluates its own, the policies of the others are evaluated as usual, and:

- Approving the group is refused with `400` and a title that starts "The aggregated requests of this approval are gated by a
  checklist" until the latest request of every deployment
  allows it. A checklist deployment must be stored `approved` or `auto_approved`; a policy deployment must not be `denied`,
  `auto_denied`, `expired` or `cancelled`. A deployment that asks a person holds nothing back: whoever approves the group
  decides it. A group whose own policies denied it cannot be approved either.
- Denying the group is refused with the same title while a checklist deployment's run is still open. Cancel the group
  instead.
- **A checklist that denies its deployment denies the group**, when the group has no action of its own. A deployment's run that
  fails with `on_checklist_fail: deny`, before or after the group is created, leaves the group `auto_denied` and its pending
  deployments `denied`. The other checklists still open are closed, and those deployments' requests end `cancelled`. A run that
  fails with `pending` or `manual` denies nothing.

Configure the approval actions so the scopes of one group use one mode.

## When to choose a checklist

Choose **checklist** mode when the gate mixes automatic conditions with steps people or external systems carry out, when you
want the item-by-item record, when a failed gate may be overridden under defined circumstances, or when you want to dry-run
the gate against any context. Policies stay for gates that are one yes-or-no verdict, and checklists are where new guardrails
start.

## Choose what a failed run does (`on_checklist_fail`)

`on_checklist_fail` is a field of the approval action, set to `deny`, `pending` or `manual`
(`np_patch {entity: "approval/action", id, body: {on_checklist_fail}}`; in Terraform, the `on_checklist_fail` argument of
`nullplatform_approval_action`). It is a write: it goes through only if this connection's token allows it, with the user's OK. The
run read shows it as `action_config.on_checklist_fail`. It is the only field checklist mode reads for a failure;
`on_policy_fail` and `on_policy_success` do nothing here. Absent or `null` reads `pending`.

| `on_checklist_fail` | A failed run | Ask for manual review |
|---|---|---|
| `deny` | The request lands `auto_denied`, terminal. Nobody is notified; the failed run stays attached and readable | Refused with `400` |
| `pending` (default) | The request stays `pending` in a **resumable fail**. Nobody is notified. The requester fixes the cause and redeploys, cancels, or asks for manual review | Offered; this is when reviewers are notified |
| `manual` | The request goes to manual review right away (`outcome_reason: requested_manual_review`) and reviewers are notified | Offered |

- Choose `pending` when the requester can fix what failed, such as a coverage threshold: a checklist also teaches. An agent
  that deployed can read each failed gate's `query`, compare it with `context_snapshot`, fix the code and redeploy.
- Choose `manual` when the requester can never resolve the failure alone, such as "deploys only from the CI key".
- Choose `deny` for checklists that should never involve a human.
- A manual review is decided by a reviewer's approve or deny reply: the direct reply a checklist-mode request accepts. What the review does afterwards: `docs/operations/request-lifecycle.md`.
- A clean pass is never symmetric with a failure: it lands the request `auto_approved` (`approved` after an override). Whether
  the approved action then starts is the next section.
- Linking a specification to an action seeds a missing `on_checklist_fail`: `docs/operations/action-association.md`.

## Choose what starts the approved action (`execution_trigger`)

`definition.execution_trigger` sits next to `items` in the specification. Approving a request does not have to start its action:

| `execution_trigger` | The approved action starts |
|---|---|
| `explicit` (default; absent or `null` reads the same) | When someone starts it: **Start deployment**, **Create scope** or **Apply changes** in the UI, or `np_create {entity: "approval/execute", id, body: {}}` (with the user's OK) |
| `automatic_approval` | On its own when no person or external system took part in the run (`automatic_run`, below). Otherwise it waits, as with `explicit` |
| `any_approval` | On its own on any approval: the run resolving `approve` or `approve_with_override`, or a reviewer approving the manual review |

- Any other value is refused when the specification is saved: `422` with `rule: execution_trigger.invalid`.
- A deployment that belongs to a deployment group never starts on its own: the group's approval starts it, under these same
  rules.
- An approval with nothing behind it to run, such as `parameter:read-secrets`, is unaffected.
- `action_item:defer`, `action_item:reject` and `action_item:resolve` execute right away on approval, whatever the trigger.
- A reviewer's approval of a manual review never starts the action under `automatic_approval`: a reply is always a person.
- The run reads the trigger from its snapshot. To change it, publish a new version and point the action at it; it applies to
  the runs created afterwards.
- `execution` on the run read (`trigger`, `automatic_run`, `on_approval`) says what an approval will do, and after the run
  resolves, what it did: `docs/operations/request-lifecycle.md`.

### `automatic_run`: did a person or an external system take part?

`automatic_run` is `false` right away when the run is `pending_override` or went to manual review. Otherwise the run is
automatic when no item counts as a person or an external system. First row that applies, per item:

| Item | Counts as |
|---|---|
| `behavior: informational`, item or group, with everything inside it | ignored |
| `behavior: override` (item or group) that passed | a person |
| `behavior: override` that did not pass, with everything inside it | ignored: the gates decided |
| `type: group` with `behavior: gate` | nothing by itself: its children count one by one |
| `type: condition` | neither |
| `type: external`, in any state | an external system, with a person possibly behind the executor |
| `type: manual` whose `applies_when` reads other items (`run.items.*`), whatever it ended as | a person |
| `type: manual` pruned when the run was created by a static `applies_when`, its own or its group's | neither |
| any other `type: manual` | a person |

An item that runs once per deployment is already expanded in this walk. A composite run is automatic only when every entry is.
