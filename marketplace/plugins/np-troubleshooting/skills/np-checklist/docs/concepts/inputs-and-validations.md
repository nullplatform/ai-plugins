# Manual item inputs and validations

A manual item can declare `inputs` (what the person fills in) and `validations` (rules that decide whether an answer
counts, and who may give it). Both live in the specification definition and are snapshotted into the run with it.

Read this before writing a manual item that has either, or before telling a person why an answer was refused. Answering
an item (the call, the errors, "Can I answer?") is `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`.

## Who answers a manual item

Anyone who can read the approval request can answer a manual item: approve it, reject it, or withdraw an answer. The
item's validations decide who among them can.

- An item with no validation that reads the `actor` is open to every reader of the request, the requester included.
- A role on the request does not narrow it. `member` and `troubleshooting` can answer too, and so can an API key that can
  read the request.
- To keep an item for some people, give it a validation that names them (below): by role with `actor.effective_roles`,
  or by permission with `actor.can_approve`.

## The actor

A rule reads three facts about the person answering:

| Field | What it holds |
|---|---|
| `actor.user_id` | Their user id |
| `actor.effective_roles` | Their roles on the request, including the ones granted at a level above it |
| `actor.can_approve` | `true` when they hold the permission to approve the request, `approval_request:approve`, granted on it or at a level above it. `false` otherwise, and for any actor that is not a user |

By default only the `admin` role holds the permission to approve a request. The organization can give it to other roles.

`actor.can_approve` is about approving the request, whatever the answer is. On an item whose rules read it, rejecting or
withdrawing an answer also takes that permission. It is resolved only when a validation reads it. When it cannot be
checked, every rule that reads it fails: the person gets the rule's `message` followed by "(whether you can approve this
request couldn't be checked: try again)", and the item stays as it was. Retry the call.

### Four-eyes and `can_approve`, side by side

Four-eyes keeps the requester from answering their own request. The requester is `$approval.requested_by`, a plain user
id: write it with no `.id`.

```json
{
  "items": [
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security sign-off",
      "validations": [
        {
          "id": "four_eyes",
          "message": "Someone other than the requester must confirm.",
          "rule": { "actor.user_id": { "$ne": "$approval.requested_by" } }
        }
      ]
    }
  ]
}
```

That rule only excludes the requester. Every other reader can still answer, so on its own it does not keep the item for
reviewers. `actor.can_approve` keeps it for the people who can approve the request:

```json
{
  "items": [
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security sign-off",
      "validations": [
        {
          "id": "can_approve",
          "message": "Only someone who can approve this request can answer it.",
          "rule": { "actor.can_approve": true }
        }
      ]
    }
  ]
}
```

On its own, that rule still lets the requester answer when they can approve their own request. Together the two read as
"someone who can approve this request, other than whoever requested it":

```json
{
  "items": [
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security sign-off",
      "validations": [
        {
          "id": "four_eyes",
          "message": "Someone other than the requester must confirm.",
          "rule": { "actor.user_id": { "$ne": "$approval.requested_by" } }
        },
        {
          "id": "can_approve",
          "message": "Only someone who can approve this request can answer it.",
          "rule": { "actor.can_approve": true }
        }
      ]
    }
  ]
}
```

To name the reviewers by role instead, read `actor.effective_roles`:
`{ "actor.effective_roles": { "$in": ["developer", "admin"] } }`.

Why no `.id`: `$approval.requested_by.id` does not resolve, and a reference that does not resolve fails the rule, so that
version of four-eyes refuses every person, not only the requester.

## Validations

`validations` are rules evaluated on the server when someone answers. They use the same query language as conditions,
against a different document:

| Root | What it holds |
|---|---|
| `inputs.*` | The values being submitted |
| `actor.*` | The person answering (above) |
| `approval.*` | `requested_by` (the requester's user id), `nrn`, `action` |
| `run.items.<id>.*` | Another item's `status`, `resolved_by`, `output`. In a fan-out child, another per-deployment item's id names its sibling: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`, "Reading another item from a child" |
| `item.*` | `id` and `intended_status`: `passed` or `failed` for an approve or a reject. On a withdrawal it is `pending`, or the status being withdrawn when the person who gave the answer asks |
| everything else | The context conditions read, with no `context.` prefix |

- A string value that starts with `$` is a reference, resolved against that document before the rule runs
  (`"$approval.requested_by"`, `"$inputs.ticket"`).
- A reference that does not resolve fails the rule closed, and the error names it. It never turns into "no check".
- A rule holding a reference `"$run.items.<id>.<field>"` (`resolved_by.user_id`, `output.<path>`) that does not resolve yet
  because that item has not finished fails with "Waiting on" and the item's title: nothing to fix, answer again once it
  finishes. A rule that reads `run.items.<id>.status` always resolves. A reference to a finished item that lacks the field
  fails with the rule's message and a note naming the unresolved path.
- A `context.`-rooted path is refused when the specification is saved (`validation.rule.context_rooted_path`).
- Each validation needs a `message` (what the person sees when it fails) and exactly one of `rule` or `external`.
  `id`s are unique within the item, and an external validation requires one.

A validation **reads the actor** when it decides who answers. That is any of:
- a rule with a key rooted at `actor` (`actor.user_id`, also inside `$and`, `$or`, `$nor`, `$not`);
- a rule with a value that reads the actor: `"$actor.user_id"`, `"$$ROOT.actor…"` or `"$$CURRENT.actor…"`, or an `actor` path in
  the `fields` of a `$dynamicPattern`;
- an external whose `external.inputs` holds a `{{ actor… }}` or `{{ context.actor… }}` placeholder.

Which validations run depends on the answer:

| Answer | What runs |
|---|---|
| Approve (`passed`) | `require_comment`, the `inputs` schema, and every validation: rules, then externals |
| Reject (`failed`) | `require_comment`, and the validations that read the actor. The form is not checked and the rules see empty `inputs` |
| Withdraw (`pending` on a decided item) | The rules that read the actor. No comment, no form, no dispatch |

Rules that check the form or the run (a field, another item's status) gate only approving.

Consequences of the table:
- Rules that read the actor gate approve, reject and withdraw alike. Whoever fails one gets `422` with the rule's
  `message`, and the item stays as it was.
- If nobody passes the rules that read the actor, nobody can reject the item either. The request it blocks waits for a
  cancel, or for its reply deadline.
- **Keep the actor and the form in separate validations.** A rule that needs the right actor and a filled-in field fails
  every reject, because the reject's form is empty. Under `$or` the same emptiness works the other way: `$ne`, `$nin` and
  `$exists: false` conditions on `inputs.*` are true on an empty form, so the rule lets anyone reject. A `"$inputs.…"`
  reference does not resolve on a reject, so the rule fails for everyone.
- **Withdrawing** is judged by who asks. The person who gave the answer has the rules replayed on that answer, with
  `item.intended_status` set to the status being withdrawn: with the stored inputs if it was an approval, with empty
  `inputs` if it was a rejection. The replay can fail, for example when a rule no longer holds. Anyone else is judged like
  a reject, with `item.intended_status` set to `pending`.
- A withdrawal clears the item's `message` and `resolved_by`; the withdrawn comment stays in the event trail. The
  submitted `inputs` stay on the item. A withdrawal needs the run to be open: once the run resolves, the call answers
  `400` "Approval is no longer pending of reply".
- Each answer, correction and withdrawal is recorded in the event trail with the answer it replaced, the answer it left,
  and the `reason` the caller sent (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`).

### Groups

`aggregation: any | all` on a group composes with validations: "either a peer developer or an account admin signs off"
is a group with `aggregation: any` and one role-rule child each. An `any` group that holds an `override` child is a save
error (`group.aggregation.any_with_override`). Override semantics are in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`.

## `inputs`: a JSON Schema for the form

```json
{
  "items": [
    {
      "id": "cab_approval",
      "type": "manual",
      "behavior": "gate",
      "title": "Change advisory board approval",
      "require_comment": true,
      "inputs": {
        "schema": {
          "type": "object",
          "required": ["cab_ticket", "risk_level"],
          "properties": {
            "cab_ticket": { "type": "string", "title": "CAB ticket", "pattern": "^CAB-\\d{4}-\\d{4}$" },
            "risk_level": { "type": "string", "title": "Risk level", "enum": ["low", "medium", "high"] }
          }
        }
      }
    }
  ]
}
```

- `schema` is a JSON Schema whose top level is `type: object`. It is checked when the specification is saved
  (`input.schema.required`, `input.schema.type`, `input.schema.invalid`) and again on every approval.
- `ui_schema` is optional layout for the form, an object. Without it the form is one vertical layout in schema order.
- An approval whose values break the schema is `422` with one `errors[]` entry per problem, `input.<field>.required` or
  `input.<field>.invalid`. A reject does not check the schema.
- `require_comment: true` makes every approve and every reject carry a `message` of its own. A blank or missing one is
  `422` with `comment.required`; the previous message and the `reason` do not stand in. A withdrawal asks for none.
- The submitted values are kept whole on the item and come back as `input_values` on the run read.
- In the event trail and the audit notifications, a schema property marked `writeOnly: true` or `format: "password"`
  appears as `[REDACTED]`. Only marks reached through `properties` or the `items` of an array count; under `$ref`,
  `allOf`, `anyOf`, `oneOf`, `patternProperties` or `additionalProperties` the value passes as is, so declare a secret
  field directly. When the redacted values exceed 8 KB, the answer record in the event trail carries `inputs_digest` instead of `inputs`: the
  sha256 of the redacted values as canonical JSON (compact, the keys of every object sorted, arrays in order).

## External validations

Instead of a `rule`, a validation can declare `external: { kind, inputs }`. A person approves, the item enters
`validating` while nullplatform dispatches the check and waits, and the answer lands when every external passes.

```json
{
  "items": [
    {
      "id": "change_ticket",
      "type": "manual",
      "behavior": "gate",
      "title": "Change ticket confirmed",
      "inputs": {
        "schema": {
          "type": "object",
          "required": ["ticket"],
          "properties": { "ticket": { "type": "string", "title": "Ticket" } }
        }
      },
      "validations": [
        {
          "id": "ticket_check",
          "message": "The ticket system did not confirm the ticket.",
          "external": {
            "kind": "ticket-check",
            "inputs": { "ticket": "{{ inputs.ticket }}" }
          }
        }
      ]
    }
  ]
}
```

The item moves like this:

```
pending   --answer, rules pass-->      validating
validating --every external passed-->  the status the person asked for
validating --an external refused-->    pending (failed_attempt recorded)
validating --the dispatch failed-->    pending (failed_attempt recorded)
```

- The rules run first. One that fails is a `422` and nothing is dispatched.
- The example reads no actor, so it runs on an approve only. On a reject, only the externals whose `inputs` read the actor
  are dispatched (`{{ actor.user_id }}`, `{{ actor.can_approve }}`), and the item lands `failed` when they pass. That
  dispatch has an empty form, so an `{{ inputs.x }}` placeholder in the same external renders `""`: if the check refuses
  an empty value, the item goes back to `pending` and nobody can reject it. Keep the actor and the content in separate
  validations. A withdrawal dispatches nothing. When an external reads the actor, only the person who gave the answer
  can withdraw it; anyone else gets `422` naming that validation, and can answer again instead.
- While the item is `validating`, an answer to it is `409` "The item has external validations in progress". Nothing times an external
  validation out (`timeout_seconds` and `on_timeout` are refused at save, `validation.external.timeout_unsupported`): an
  item whose callback never arrives stays `validating` until the request expires or is cancelled. To diagnose one, see
  "Diagnose an item stuck `validating`" in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/troubleshooting.md`.
- `external.kind` is required on every external. The validation needs an `id`, because the callback addresses it.

### The workflow side

The dispatch is a notification with action `checklist:item:validation_dispatched`, routed by `kind`. It carries the run,
the item, the `validation_id`, the rendered `inputs`, a `callback_url` and a `callback_token` that works for this
validation only. A workflow subscribes with the plugin `np-checklist-trigger` set to that action; the trigger exposes
`validationId`, `callbackUrl`, `callbackToken` and `inputs`.

An external validation is a different contract from an external item's dispatch:

| | External item | External validation |
|---|---|---|
| Notification action | `checklist:item:dispatched` | `checklist:item:validation_dispatched` |
| Callback | `PATCH …/items/{itemId}` with `{ status, … }` | `POST …/items/{itemId}/validations/{validationId}` with `{ passed, message?, details? }` |
| Token | scoped to the item | scoped to the validation |
| The item's fate | what the executor reports | decided by the approvals API from the validation results |

The workflow closes the validation with the workflow plugin `np-checklist-validation-resolve`, which calls
`POST /approval/{id}/checklist/items/{itemId}/validations/{validationId}` with body `{ "passed": boolean, "message"?,
"details"? }`.

- The result applies to the answer it was dispatched for. If the item was answered again since (a second approver, or a
  correction), the callback answers `409` "The validation result belongs to an earlier dispatch: the item was answered again since, and this
  result was not applied". It applies nothing: treat it as final and do not retry. A callback for a run that already resolved is recorded and answers as normal.
- A callback for a validation the item is not waiting on answers `400` "The requested item state transition is not allowed". A body without a
  boolean `passed` answers `422` "The provided item status is not valid".

## What the run read shows

Per item, on `GET /approval/{id}/checklist` (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md` has the whole read):

| Field | What it holds |
|---|---|
| `inputs` | The declared schema |
| `input_values` | What the person submitted |
| `validations[]` | `{ id, type: "rule" \| "external", message }` for each declared validation. The `message` is what the validation checks and what a failure shows |
| `validation_states` | Per validation: `status` (`passed`, `failed`, `dispatched`, `dispatch_failed`), and for an external its `message`, `details`, `at` |
| `resolved_by` | `{ user_id, effective_roles, at }` of whoever answered; `null` after a withdrawal or a refused external |
| `failed_attempt` | After an external refused or failed to dispatch: `{ user_id, at, intended_status, validation_id, reason }`, `reason` being `refused` or `dispatch_failed`. `null` otherwise |
| `state.pending_status` | While `validating`: the status the person asked for |

`failed_attempt` is the only trace of who tried, because `resolved_by` is cleared with the item. It goes away at the next
answer or when the item reaches a final status. To answer "why is this item back to pending, and who tried?", read
`failed_attempt`, then `validation_states` for the validation it names.

## Common mistakes

1. `$approval.requested_by.id`: refuses everyone. Use `$approval.requested_by`.
2. Four-eyes alone on an item meant for reviewers: every reader but the requester can answer. Add `actor.can_approve` or
   a role rule.
3. One rule on the actor and the form: it fails every reject.
4. Expecting a rule that reads the actor not to block a reject or a withdrawal: it does.
5. A `context.`-rooted path in a rule: refused at save.
6. `timeout_seconds` or `on_timeout` on an external validation: refused at save.
7. Resolving a validation with the external item's plugin: a validation callback needs
   `np-checklist-validation-resolve`.
