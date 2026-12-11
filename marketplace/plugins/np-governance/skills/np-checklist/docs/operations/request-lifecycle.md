# After the run: the request lifecycle

What an approval request in checklist mode waits on, and what happens when its run resolves: who acts next, what starts the
approved action, how long it can still be started, how a request is cancelled, denied or expires, and what the approval card
carries. It is written to stand alone: every field and rule it uses is explained here. To answer a manual item, read
`docs/operations/manual-approvals.md`.

Ids are opaque and never ordered. Examples use approval `1001` and action `2001`.

Writes (`np_create`) go through only if this connection's token allows them. Confirm with the user first: a cancel, an
execute and a manual review change a real request.

## Read the state

| Field | Where | Says |
|---|---|---|
| `status` | the request | `pending`, `approved`, `auto_approved`, `denied`, `auto_denied`, `cancelled`, `expired` |
| `execution_status` | the request | What happened to the action behind an approval: `pending` (approved, not started), `executing`, `success`, `failed`, `expired` |
| `waiting_on` | the run read, and inside `checklist` on every read of the request | Who must act next: `system`, `requester`, `reviewer` or `null` |
| `accepts_reply` | every read of the request | Whether a reply would be accepted now |
| `execution` | the run read | What approving this run does: `{ trigger, automatic_run, on_approval }` |

- `np_list {entity: "approval/checklist", params: {id: 1001}}`: from the result, take `aggregate_status`, `final_outcome`,
  `outcome_reason`, `waiting_on`, `available_actions` and `execution`.
- `np_read {entity: "approval", id: 1001}`: from the result, take `status`, `execution_status`, `accepts_reply`, `mode` and
  `checklist.waiting_on`.

An error answers a `status`, a `title` and a `detail`: match on status and title.

## Who the request waits on: `waiting_on`

| `waiting_on` | Means | You do |
|---|---|---|
| `system` | The platform is working: a condition or external check is running, an answer's validations are running, or the run is combining results. | Nothing. Read again. If it does not move, the external item's logs and the run's events say why (`needs CLI`: `docs/operations/runs-inspection.md`, "Events" and "Item logs"), and check "Expiry". |
| `requester` | Either the run failed and the request stays open (the resumable fail, below), or an on-demand item nobody started is waiting and nothing automatic is running. | For a failed run: fix the cause and redeploy, cancel, or ask for manual review, as the user decides. For an on-demand item: only the requester starts it; the skill has no call for it. A retry of an item is a different move: while the run is open, it dispatches again an external item that ended `failed` or `timed_out`, for the team that owns the run's NRN, and this server has no tool for it. An on-demand item is an external item that waits for the requester to start it (`external.trigger: on_demand`). |
| `reviewer` | A person must answer: the open items are manual ones nobody answered, or the run went to manual review. | Tell the user who is needed. Answer an item as `docs/operations/manual-approvals.md` says. For a manual review, see "Manual review". |
| `null` | The request is not pending, or nothing is left to decide. | Read `status` and `execution_status`. |

- When several parties could be meant, the order is `system`, then `requester`, then `reviewer`: reviewers are called once
  their answer is the only thing missing. A deployment group's run waits on what each of its checklists waits on, in the same
  order.
- Treat an unknown value as "wait": new values may appear.

## When a reply decides: `accepts_reply`

`accepts_reply` is `true` when a reply would be accepted now. A reply is the approve or deny link of the approval card, or a
direct approve or deny (`np_create {entity: "approval/approve", id, body}`, `np_create {entity: "approval/deny", id, body}`). It is a fact about the request, not about who asks, and it is absent when the API
cannot tell.

- **In checklist mode it is `true` only while the run waits on a manual review**: the run resolved with
  `outcome_reason: requested_manual_review`.
- **While the run is open, it is `false`.** Reviewers answer the items instead (one answer per item), where each item's own
  rules on who may answer run. A direct approve or deny then answers `400` ("Approvals in checklist mode are resolved by their
  checklist, not by a direct approve or deny").
- **It is `false` once the request is not pending.**
- **It does not look at who asks.** The requester of a checklist request cannot decide its manual review: that reply answers
  `400` ("Approving or denying an approval in checklist mode requires an approver who is not the requester").

## The failed run

When the run resolves `fail`, the action's `on_checklist_fail` decides what the request does:

| `on_checklist_fail` | Request | Run | Next |
|---|---|---|---|
| `deny` | `auto_denied`. Nobody is notified; the entity learns of the denial. | `resolved`, `final_outcome: fail`, still readable | Nothing: read the failed items. |
| `pending` (the default, and what an unset value reads as) | Stays `pending` and nothing fires. | `resolved`, `final_outcome: fail` | `waiting_on: requester`. The resumable fail. |
| `manual` | Stays `pending`; the card goes to reviewers. | `resolved`, `final_outcome: fail`, `outcome_reason: requested_manual_review` | `waiting_on: reviewer`, `accepts_reply: true`. |

Choosing a value belongs to setting up the action; this page covers what follows once one is set. On a deployment group's run, the strictest value among its checklists that failed or are still open applies.

### The resumable fail (`pending`)

The request is open and waits for the requester. The requester has three moves:

1. **Fix the cause and redeploy.** Read which items failed in `items[]` of the run read (`status: failed`, `message`,
   `state.details`). This is the preferred move when the failed checks are something the requester can change.
2. **Cancel** the request ("Cancel and deny", below).
3. **Ask for manual review** (below). This is when reviewers are first notified.

`available_actions` on the run read lists `cancel` and, for a reader who may act for the requester, `ask_for_manual`.

### Ask for manual review

`needs CLI: asking for manual review` — no tool does it yet: the requester asks for it in the nullplatform UI. It takes an
optional `reason`, such as "Coverage gate is a known false positive".

It hands the request to its reviewers. Ask the user first: it notifies real people, and it cannot be undone.

It works when all three hold:

1. The run is still evaluating, or it resolved `fail` and was not already sent to review.
2. The request is still `pending`.
3. The action's `on_checklist_fail` is not `deny`. On a deployment group's run, the effective fail path across its checklists
   applies: the strictest among the checklists that failed or are still open, so an open checklist whose action says `deny`
   refuses the call until that checklist ends. Wait for it, then read again.

And the caller is the requester, or a user allowed to make the request.

Effect: every item still open is closed as `cancelled`; the run resolves `fail` with
`outcome_reason: requested_manual_review`; callback tokens of external items are revoked; the card goes to the reviewers. The
`reason` text reaches only the messages of the items it closes. The call answers `200`:

```jsonc
{ "checklist_run_id": "crun_0000000000000001", "final_outcome": "fail", "approval_request_status": "pending", "next_step": "manual_approval_required" }
```

| Status | Title | Cause |
|---|---|---|
| `400` | "Approval is no longer pending of reply" | The run already resolved in another way, or the request is no longer pending. |
| `400` | "The approval action does not have a manual fallback" | `on_checklist_fail` is `deny`. |
| `403` | "Only the original requester can perform this action" | The caller is neither the requester nor allowed to make the request. |

### Manual review

A run in manual review is resolved: a person decides the whole request. The reviewer decides with the card's approve
and deny links, or with a direct approve or deny under their own token and permission to decide on that request.
It is the reviewer's call, not a step of this skill. The tools are `np_create {entity: "approval/approve", id: 1001, body}`
and `np_create {entity: "approval/deny", id: 1001, body}` (`np_describe {entity: "approval/approve", include_body_schema: true}`
gives the body and the parameters): send one only when the user is that reviewer and asks for it, since the decision is made
under the identity behind this connection.

- **Approve:** the request becomes `approved`, the execute window starts (below), and the action starts or waits as
  `execution.on_approval` says.
- **Deny:** the request becomes `denied` and the entity learns of the denial.
- **The requester cannot decide.** A reviewer other than the requester must.
- A reply to a request already decided answers `400` ("Approval is no longer pending of reply"); one to an expired request
  answers `400` ("Approval request is expired").

## Approved: what starts the action

A run that resolves `approve` makes the request `auto_approved`; `approve_with_override` makes it `approved`. A manual review a
reviewer approves makes it `approved`. Whether the action then starts on its own is the specification's `execution_trigger`, read
as `execution.on_approval` on the run read:

| `on_approval` | Means |
|---|---|
| `execute` | Approving starts the action. `execution_status` goes `executing`, then `success` or `failed`. |
| `wait` | Someone starts it. The request is `approved` or `auto_approved` with `execution_status: pending`. |

| `execution_trigger` | The action starts on its own when |
|---|---|
| `explicit` (the default) | Never: someone starts it |
| `automatic_approval` | No person and no external system took part in the run; otherwise it waits |
| `any_approval` | The run approves in any way, or a reviewer approves the manual review |

Whatever the trigger: approving an action item transition (`action_item:resolve`, `action_item:defer`, `action_item:reject`)
applies it right away, and a deployment that belongs to a deployment group never starts on its own: the group's approval starts
it. Choosing a trigger belongs to writing the specification; across a deployment group, the strictest trigger among its checklists applies.

### Start it: `np_create {entity: "approval/execute", id, body: {}}`

When `on_approval` is `wait`, `np_create {entity: "approval/execute", id: 1001, body: {}}` starts the action. Starting an
action changes real resources, so **ask the user first**, or let them press Start in the nullplatform UI.

- It answers `200` with the request after the attempt. Read `execution_status`: `success` when the action started, `failed`
  when it did not.
- When the approval has a callback to run, repeating it on a request that already ran, or that is `executing` right now, does
  nothing and answers `200`: the action is not sent twice. Without a callback and without an execute window, a repeat answers `400`, as `can_execute` explains; with a window, it
  answers `200` again.
- A request whose execution `failed` can be started again, inside the execute window.
- A request still `executing` after 60 seconds has lost its executor: while its execute window is open, it can be started
  again or cancelled.

## The execute window

An action can carry `allowed_time_to_execute`, in milliseconds. It is how long an approved request can still be started.

- **It starts at the moment the request is approved**, by any route: a run approving on its own, an item answer, an override, a
  manual review. The deadline is that moment plus the window. A deployment group's approval takes the shortest window among its
  checklists' actions that have one.
- **An action with no window has none:** the approved request can be started while its `execution_status` is `pending`, until
  its reply deadline passes (see "Expiry"): that deadline keeps running after approval.
- **A window that is set but is not a positive number refuses the approval.**
- **The deadline is not served.** No read carries it; compute it from the approval time and the action's
  `allowed_time_to_execute` (`np_read {entity: "approval/action", id: 2001}`), or read `can_execute`.

`needs CLI: asking whether an approved request can still be started (can_execute)` — no tool does it yet. In its place, work
the answer out from the request's `status` and `execution_status` (`np_read {entity: "approval", id: 1001}`) and the
deadline above.

`can_execute` answers `{ "can_execute": true|false, "message": "..." }`:

| `can_execute` | `message` | Means |
|---|---|---|
| `true` | "Approval is approved and not expired to execute" | Start it now. |
| `false` | "Approval is already executed" | It ran, for an approval that has a callback to run. Nothing to do. |
| `false` | "Approval is expired to execute" | The window closed. |
| `false` | "Approval is not pending to execute" | The action has no window and its `execution_status` is not `pending` (it is `executing`, or it ended, with no callback to run again). |

A request that is not approved answers `false` with "Approval is not approved", or "Approval is expired" when its reply
deadline passed, even after approval and before the action started.

**After the window closes:**

- `execution_status` reads `expired`.
- Starting it (`np_create {entity: "approval/execute", id, body: {}}`) answers `400` ("The approval request cannot be executed"). The body gives no
  reason; `can_execute` does.
- Cancelling it (`np_create {entity: "approval/cancel", id, body: {}}`) answers `400` ("Only pending or approved approvals can be cancelled").
- **The thing waiting on the approval may still be waiting.** Closing the window does not tell a deployment or a scope to
  proceed, and neither call above releases it. Check the entity's state and tell the
  user: releasing it is outside this skill.
- **An approval whose action ran and succeeded keeps reading `success`** after its window. One with nothing behind it to
  run, such as a secret read, reads `expired` once its window closes.

So an approved request the user does not mean to start should be cancelled before the window closes, and one they do mean to
start should be started inside it.

## Cancel and deny

| | Cancel | Deny |
|---|---|---|
| What it is | The requester withdraws the request | A reviewer decides no |
| Call | `np_create {entity: "approval/cancel", id, body: {}}` | The deny link of the card, or `np_create {entity: "approval/deny", id, body}` |
| Request becomes | `cancelled` | `denied` |
| When | While the request is `pending`, or `approved` or `auto_approved` and still inside its execute window, either not yet started or `executing` for more than 60 seconds | While a manual review waits, and only by a reviewer who is not the requester |
| Side effects | An open run is cancelled with it; the entity's cancel callback is sent; on a deployment group, the pending approvals that belong to it are cancelled | The entity's denial callback is sent |

- Cancel answers `400` ("Approval request is expired") for an expired request, and `400` ("Only pending or approved approvals can
  be cancelled") outside the cases the table's "When" row lists.
- A request the run denied on its own (`on_checklist_fail: deny`) is `auto_denied`, not `denied`.
- The cancel call is `np_create {entity: "approval/cancel", id: 1001, body: {}}`.

Cancelling ends a real request, so ask the user first.

## The approval card

The approval notification (the card) goes to reviewers when a person must decide: after a manual review is asked for, and when a run
fails with `on_checklist_fail: manual`. A checklist-mode request has no card while its run is simply open: reviewers answer the
items in the runner.

When a reply would decide the request, the card's context carries a `checklist` excerpt next to the usual keys (`approval_id`,
`approve_url`, `deny_url`, `requested_by`, `action`, `details`):

| Key | Holds |
|---|---|
| `review_reason` | Why a person is asked: `checks_failed` (the gates had failed) or `review_requested` (the requester escalated while checks were still running) |
| `applied_items_total` | How many checks applied |
| `passed_items_total` | Of those, how many passed |
| `failed_items` | The checks that made the checklist fail, each `{ id, title, group_title, specification_name }` |
| `failed_items_total` | How many checks failed |

- **The card carries it from the first moment.** A run that fails while the request is being created, with `on_checklist_fail:
  manual`, sends a card that already holds `checklist`.
- **It is bounded.** `failed_items` can hold fewer entries than `failed_items_total`, and long texts end in an ellipsis. For
  everything, read the run (`np_list {entity: "approval/checklist", params: {id}}`).
- **What counts:** items that are not groups, not overrides, not hidden from approvers and not `skipped`. A check failed when it
  ended `failed` or `timed_out`, is not informational, and no group above it passed anyway. A deployment group lists one failure
  per failed checklist first.
- **The key is absent** when a reply would not decide the request, and a policy-mode request never carries it. Do not parse it
  from a card of a run still evaluating.

## Expiry

An action's `time_to_reply` (milliseconds) is how long a request waits for a decision.

- **The deadline is set when the request is created**: its creation plus `time_to_reply`. On a deployment group's run, it is the
  shortest `time_to_reply` among its checklists' actions that have one. An action with no `time_to_reply` never expires its
  requests.
- **From that deadline every read of the request says `status: expired`**, whatever is stored: an approved, executed, denied or
  cancelled request included, and approving does not stop the deadline. Replying to it and cancelling it are refused, `execute`
  answers `400`, and `can_execute` answers `false` with "Approval is expired". The one exception is on `execution_status`, not
  on `status`: an approved request whose action ran and succeeded keeps `execution_status: success`, so an executed request
  reads `status: expired` next to `execution_status: success`. The reverse does not hold: an expired or cancelled request
  can read `success` or `failed` without its action having run, so `execution_status` alone does not tell; check the
  entity's own state.
- **The run has its own `expired`**: `final_outcome: expired` and a `checklist.expired` event, counted from the run's start plus
  `time_to_reply`. On a composite run, the group request's deadline decides. Until the run records it, the run can
  still read as it stood (`pending_items`, say) next to a request that reads `expired`. Go by the request's `status` for what a
  reply or a cancel will do, and tell the user if the run does not catch up.
- **Do not assume an expired request released or cancelled what waits on it.** The deployment or scope behind it may still be
  waiting. Check the entity's state and tell the user.
- **`allowed_time_to_execute` is not the expiry of a run.** It acts after approval and turns `execution_status` into `expired`;
  the run's outcome stays `approve`.
