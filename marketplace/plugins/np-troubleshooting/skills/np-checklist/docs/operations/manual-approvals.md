# Manual approvals and overrides

Operations on the items a person answers: every `type: manual` item, whatever its `behavior`, `override` included. A
person approves it, rejects it, or withdraws an answer.

The wire contract is one call, with the caller's token deciding who answered:

```
PATCH /approval/{id}/checklist/items/{itemId}
{ "status": "passed" | "failed" | "pending", "message"?, "inputs"?, "reason"? }
```

| Answer | `status` | Script `--decision` |
|---|---|---|
| Approve | `passed` | `approve` |
| Reject | `failed` | `reject` |
| Withdraw a decided answer | `pending` | `withdraw` |

- The body carries no actor: the caller's token decides who answered.
- `message` is the comment. `inputs` are the form values (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`). `reason` is why the
  person answers as they do, for the event trail only; it is a string, blank counts as absent, and any other type or a
  very long one answers `422` "The provided item status is not valid".
- A success answers `{ item_id, status, checklist_aggregate_status, checklist_resolved }`. With external validations the
  `status` is `validating`.
- Only manual items take a person's answer. A condition, an external item or a group does not.
- Who may answer is decided by the item's validations (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`, "Who answers a manual
  item"). Before sending anything, ask the run read.

## Can I answer?

Read the run with your own token. Each pending manual item carries `actionable_by_me`, per reader:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/get_run.sh --approval-id 1001 \
  | jq '.items[] | select(.actionable_by_me) | {id, title}'
```

`actionable_by_me` says whether the item's validations that read the actor let THIS reader answer it, approving or
rejecting, judged as the write judges them:
- An item with no validation on the actor is actionable for every reader of the request, the requester included. A
  four-eyes-only item is actionable for every reader except the requester.
- It is judged before anything is sent, so what only the answer shows (the comment, an external validation) counts as
  yes, and so does a rule that reads the form when some form could pass it: every part of the rule that does not read the
  form must pass for this reader. `true` does not promise the answer is accepted.
- A rule on `actor.can_approve` that cannot be checked counts as no.
- On a resolved run no item is actionable. Only a pending manual item can be `true`.
- It answers for approving and rejecting. A withdrawal is judged by who gave the answer, and the write decides it.

The run read's `items_summary.first_pending_actionable_by_me` follows the reader for manual items. It still names any
pending external item, for every reader: an external's status is reported by its executor, not answered by a person.

### The approvals list does not answer per reader

Each row of `GET /approval` and `GET /approval/{id}` carries `checklist.items_summary.first_pending_actionable_by_me`.
There it is computed for the requester, not for the reader: it names the first pending manual or external item, the same
for everyone. It says which requests wait on a person, not whether you can answer:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/list_runs.sh \
  --nrn "organization=1:account=2:namespace=3" \
  --status pending \
  | jq '.results[] | select(.checklist.items_summary.first_pending_actionable_by_me) | {
      approval_request_id: .id,
      item: .checklist.items_summary.first_pending_actionable_by_me,
      entity: .entity_name,
      action: .entity_action
    }'
```

For each request it names, call the run read as the reader to learn whether they can answer.

## Approve

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh \
  --approval-id 1001 \
  --item-id security_signoff \
  --decision approve \
  --message "Threat model reviewed, no auth surface changes."
```

What the call does, in order. The first refusal wins:
1. The body is checked (`status` present, `reason` a string): `422` "The provided item status is not valid".
2. The token must be a valid user token: `401` otherwise.
3. The caller needs to read the request: `403` "Insufficient permission" otherwise.
4. The request needs a checklist run: `404` "Checklist run not found" otherwise.
5. The item must be in the run, and not a group.
6. A resolved run takes no answer.
7. A person answers manual items only, with `passed`, `failed`, or `pending` to withdraw a decided answer.
8. An item waiting on its dependencies takes none, and neither does one born `failed` because it reads a single deployment
   on a group run that cannot resolve it.
9. The status must be a move the item allows: `passed` or `failed` on a `skipped`, `cancelled` or `timed_out` item is
   refused. An item still `validating` takes none either.
10. The comment, the form and the validations run (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`, "Validations"). Any failure
   is a `422` and nothing is written.
11. The answer is written: status, `message`, `inputs`, and who answered (`resolved_by`). The run is aggregated again and
   may resolve.

When the run resolves `approve`, what starts the approved action is `execution.on_approval` on the run read. When the
action sets an execute window, it starts then. Both are in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`.

An answer can be corrected while the run is open with another PATCH on the same item. Each correction is recorded in the
event trail with the answer it replaced. A `retry` on a manual item answers `400` "The item is not in a retryable state": a manual
answer is corrected or withdrawn with the PATCH, never retried.

## Reject

Same call, `--decision reject`:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh \
  --approval-id 1001 \
  --item-id security_signoff \
  --decision reject \
  --message "Auth changes require a full pentest first."
```

- A reject runs only the validations that read the actor, and the rules see empty `inputs`. It needs no `--inputs`.
- On a `gate` item, a reject that leaves no way for the run to approve resolves the run `fail` at once, and nobody can
  withdraw it afterwards. If an `override` can still approve, the run waits in `pending_override`. What a failed run does
  to the request is the action's `on_checklist_fail` (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`): with `deny`, one reader's rejection
  denies the request.
- On an `informational` item, a reject is recorded and changes no outcome.
- If an external validation reads the actor, the item goes `validating` and lands `failed` only when they pass.

## Withdraw

Take back a decided answer while the run is open:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh \
  --approval-id 1001 \
  --item-id security_signoff \
  --decision withdraw \
  --reason "Approved the wrong request."
```

- It sends `status: pending` to a `passed` or `failed` manual item. Sent to anything else it is `403`, title "A person
  answers manual items with passed or failed, or withdraws a decided answer with pending".
- The rules that read the actor decide who may withdraw. For the person who gave the answer, they are replayed on that
  answer and can fail; anyone else is judged as for a reject. An external validation that reads the actor lets only the person who gave the answer withdraw it
  (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`, "Validations").
- The item returns to `pending`, with its `message` and `resolved_by` cleared. Items that waited on the answer are
  decided again.
- No comment and no form are asked. `--reason` goes to the event trail.
- Once the run resolves, a withdrawal answers `400` "Approval is no longer pending of reply".

## Comments

An item with `require_comment: true` needs a non-empty `message` of its own on every approve and every reject. A blank
one, or one that is not a string, is `422` with `errors: [{ "validation_id": "comment.required", ... }]`, next to any
other failure of the same call. The previous message does not count and neither does `reason`. A withdrawal needs none.
Pass `--message` on every approve and reject of such an item.

## Each child of a fan-out

An item that fans out has one child per deployment. A person answers each child on its own, with the id the run read
prints for it in `items[].id`. In a run that covers several specifications (a deployment group) that id carries an
`s<n>__` prefix: use it as printed, because an id the run does not hold answers `400` "The checklist specification ID is not valid".
List the children, then answer one:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/get_run.sh --approval-id 1001 \
  | jq '.items[] | select(.resource) | {id, resource, status, actionable_by_me}'
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh --approval-id 1001 --item-id security_signoff__501 --decision approve --message "Reviewed."
```

On a deployment group's run the id carries its prefix, `s1__security_signoff__501`.
`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md` says how a fan-out is built, and `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` says how a group's runs are
composed.

## Override

An override is a manual item with `behavior: override`. It is answered with the same call and the same rules as any
manual item, so give it validations that say who may grant it: with none on the actor, anyone who can read the request
can.

- The call does not check that a gate failed first. The run waits in `pending_override` once its gates have failed and an
  override can still approve; approving the override then resolves it.
- When an override carries the approval, the run resolves `final_outcome: approve_with_override`, and the run read's
  `override_metadata` holds `{ item_id, user_id, message, inputs, at }`: who granted it, with what comment and form.
- `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md` has what an override does to the outcome, and where one may sit.

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh \
  --approval-id 1001 \
  --item-id cab_override \
  --decision approve \
  --message "P0 incident: hotfix needed by EOD, security re-review queued."
```

To get past a failed condition or external item, answer an override. Forcing one with this script is
`403` ("A person answers manual items with passed or failed, or withdraws a decided answer with pending"): an external's
status is reported by its executor.

## Errors

Match on the status and the title. A business error's body has no `code`; only the `403` of a missing permission carries
one, the generic `forbidden`.

| HTTP | Title | Meaning | What to do |
|---|---|---|---|
| `422` | "The provided item status is not valid" | The body has no `status`, or the `reason` is not a string or is too long | Fix the body |
| `401` | "Checklist callback token is invalid" | The token is neither a valid callback token nor a valid user token | Log in again |
| `403` | "Insufficient permission" (`code: "forbidden"`) | The caller cannot read the request, or it does not exist | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/permissions.md` |
| `404` | "Checklist run not found" | The request exists and has no checklist run | Check the mode with `GET /approval/{id}` |
| `400` | "The checklist specification ID is not valid" | No such item in the run | Take the id from `items[].id` of the run read |
| `400` | "The requested item state transition is not allowed" | The id is a group, or the item's status takes no answer (`skipped`, `cancelled`, `timed_out`) | Answer a child, or leave it |
| `400` | "Approval is no longer pending of reply" | The run is resolved, or the item's entry in a group already failed and closed | Nothing to answer. Read the run |
| `403` | "A person answers manual items with passed or failed, or withdraws a decided answer with pending" | The item is not manual, or the status is not one a person sends | Not a role problem. Answer a manual item with `passed`, `failed`, or `pending` to withdraw |
| `400` | "The item is waiting on other items" | The item waits on other items | Answer once they finish |
| `400` | "The item reads a single deployment on a deployment group run and this run cannot resolve it; a new run of the group evaluates it again (the item's details say why)" | The item reads a single deployment on a group run that cannot resolve it | A new run of the group evaluates it again |
| `409` | "The item has external validations in progress" | An external validation of the item is running | Wait for the callback |
| `422` | "One or more item validations failed" | A validation refused the answer. Nothing was written | Read `errors[]` |
| `400` | "The item is not in a retryable state" | A `retry` on a manual item | Correct or withdraw the answer instead |

The `422` "One or more item validations failed" body has a detail naming the item and `errors[]`, one entry per failure:
`{ "validation_id", "message" }`. Match on the status, the title and `validation_id`.

| `validation_id` | Cause |
|---|---|
| `comment.required` | The item has `require_comment: true` and the call has no `message` of its own |
| `input.<field>.required`, `input.<field>.invalid` | The form breaks the item's `inputs.schema` (approve only) |
| a validation's `id` (`validations[<index>]` when it has none) | That rule refused the caller. `message` is the rule's own, with "(rule references unresolved path: …)" added when a reference did not resolve |
| a validation's `id`, when the rule reads an item that has not finished | The message is `Waiting on "<title>": it hasn't finished yet, so this can't be checked`; with several items it lists
each title and says "they haven't". Wait for that item, then answer again |
| the id of a rule that reads `actor.can_approve` | Same, and the message contains "(whether you can approve this request couldn't be checked: try again)". Retry |

## Audit trail

Every answer, correction and withdrawal leaves a record in the event trail: the answer it replaced, the answer it left,
the actor, and the `reason`. Read them with `list_events.sh` (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`). Inputs in them are
redacted as `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md` describes.

## When the run fails and a person should decide

Handing a failed or still-running checklist to a human review (`ask_for_manual.sh`) is not an answer to an item. It is
`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`.
