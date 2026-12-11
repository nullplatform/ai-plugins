# Inspecting checklist runs

Find the approval requests that run in checklist mode, read a run as the API serves it, and follow its events and item logs.
Reading one request's run, events and logs needs only the permission to read that approval request.

Ids are opaque and not ordered: never take the "latest" or "first" of anything from an id. Order by `created_at`, or by
`version` for specifications.

## Find the requests

```
np_list {entity: "approval", filters: {nrn: "organization=1:account=2:namespace=3"}}
np_list {entity: "approval", filters: {nrn: "organization=1:account=2:namespace=3", status: "pending"}}
```

The first lists the requests under an NRN (the NRNs below it included), the second only those still open. From the result,
keep the rows whose `mode` is `checklist`.

The API has its own filter for this, `mode`, which takes `policy`, `checklist` or `manual`, and a `limit` that
sets the page size. `needs CLI`: neither is a filter the tool sends for this list, so `np_list` leaves them out
and says so. To narrow the list, use the filters it does declare (`status`, `entity_name`, `entity_action`,
`approval_action_id`, `dimensions`), or query the Customer Lake. Keep `nrn` on every call: without
it the list needs the permission to list every request of the organization.

- **`status`** filters the stored status of the request. A request reads `expired` once its reply deadline has passed,
  whatever is stored, so `status: "pending"` can return rows that read `expired`.
- **The order of the list is not promised.** Sort by `created_at`.
- **`accepts_reply`** is on every row: whether the card's approve and deny links, or a direct approve or deny call, would be
  accepted now. It is a fact about the request, not about you, and it is absent when the API cannot tell. What it means in
  checklist mode: `docs/operations/request-lifecycle.md`.

Each row carries a `checklist` summary next to the request fields:

```jsonc
{
  "id": 1001,
  "nrn": "organization=1:account=2:namespace=3",
  "entity_name": "deployment",
  "entity_action": "deployment:create",
  "status": "pending",
  "execution_status": "pending",
  "mode": "checklist",
  "accepts_reply": false,
  "checklist_run_id": "crun_0000000000000001",
  "checklist": {
    "run_id": "crun_0000000000000001",
    "aggregate_status": "pending_items",
    "final_outcome": null,
    "outcome_reason": null,
    "waiting_on": "reviewer",
    "items_summary": {
      "total": 5, "passed": 3, "failed": 0, "pending": 2,
      "skipped": 0, "undetermined": 0, "hidden": 0,
      "first_pending_actionable_by_me": "security_signoff"
    },
    "action_config": { "on_checklist_fail": "pending" }
  }
}
```

- `items_summary` is the summary the run read carries (below), computed for the requester on a list row.
- `waiting_on` says who the request waits on. It is read with the run: see "What the run says now".
- For analyses across many requests (every run that took more than a day to resolve), query the Customer Lake with
  `np_lake_query` (the `np-lake` skill) instead of paging this list.

## Read one run

```
np_list {entity: "approval/checklist", params: {id: 1001}}
```

`id` is the approval request's id. An approval that does not exist answers
`400` ("Approval request not found"); one that has no run answers `404` ("Checklist run not found").

```jsonc
{
  "id": "crun_0000000000000001",
  "approval_request_id": 1001,
  "specification_id": "spec_0000000000000001",   // null on a composite run (below)
  "aggregate_status": "pending_items",
  "final_outcome": null,
  "outcome_reason": null,
  "waiting_on": "reviewer",
  "started_at": "2026-04-30T12:01:00Z",
  "resolved_at": null,
  "items": [
    {
      "id": "coverage_gate", "type": "condition", "behavior": "gate", "severity": "major",
      "title": "Coverage above 80%", "group_id": null,
      "status": "passed", "sub_status": null, "message": "condition_met",
      "state": { "status": "passed", "message": "condition_met", "details": { "query": { "build.metadata.coverage.lines.percent": { "$gt": 80 } } } },
      "visibility": "visible"
    },
    {
      "id": "security_signoff", "type": "manual", "behavior": "gate", "severity": "major",
      "title": "Security sign-off", "group_id": null, "require_comment": false,
      "status": "pending", "sub_status": null, "message": null,
      "actionable_by_me": true,
      "failed_attempt": null,
      "visibility": "visible"
    }
  ],
  "items_summary": { "total": 2, "passed": 1, "failed": 0, "pending": 1, "skipped": 0, "undetermined": 0, "hidden": 0, "first_pending_actionable_by_me": "security_signoff" },
  "available_actions": ["cancel"],
  "action_config": { "on_checklist_fail": "pending" },
  "execution": { "trigger": "explicit", "automatic_run": false, "on_approval": "wait" },
  "specification_snapshot": { /* the specification as of run creation */ },
  "context_snapshot": { /* the context the run evaluated */ }
}
```

The items are `items[]`, in definition order, groups included, each with its `status` and its `state`. A group is listed after
its children: group membership is given by `group_id` and `children`, not by position.

The run read repeats `specification_id` and `specification_snapshot` as `template_id` and `template_snapshot` for older
clients. Read the `specification_*` ones.

### The run

- **`aggregate_status`** is `pending_items` (items still open), `pending_aggregation` (the platform is combining results),
  `pending_override` (the gates failed and an override item can still decide) or `resolved`.
- **`final_outcome`** is set once resolved: `approve`, `approve_with_override`, `fail`, `cancelled` or `expired`.
- **`outcome_reason`** is a token, not prose. By outcome: `approve` reads `null`, `vacuous`, `vacuous_not_applicable` or `short_circuit`; `approve_with_override`
  always `null`; `fail` reads `gate_failed`, `expression_failed`, `short_circuit`, `child_denied`, `requested_manual_review`
  or `aggregation_parse_error: …`; `cancelled` reads `approval_cancelled` or `superseded_by_aggregator`; `expired` reads
  `expired`. It is `null` while the run is open. On a composite run, an `approve` reads `null` at the run whatever its
  entries' reasons. What each means:
  `docs/concepts/aggregation.md`, "Outcomes".
- **`started_at`, `resolved_at`.**
- **`specification_snapshot` and `context_snapshot`** are the specification and the context as they were when the run began.
  They are large: from the result, take only the parts you need.

### What the run says now

- **`waiting_on`** is `system`, `requester`, `reviewer` or `null`. It is the same value the list rows carry.
  `docs/operations/request-lifecycle.md` says what to do for each.
- **`available_actions`** is what the reader can do with the request now: `cancel` while it is pending, `override` while the run
  holds for an override, and `ask_for_manual` for a reader who may act for the requester while a manual review is still
  possible. It is empty once the request is approved, auto-approved, denied, auto-denied, cancelled or expired. An approved
  request that has not started can still be cancelled, though `available_actions` does not list `cancel` for it.
- **`action_config.on_checklist_fail`** is the action's fail path: `deny`, `pending` (also what an unset value reads as) or
  `manual`.
- **`execution`** says what an approval of this run does with the action behind it: `trigger` is the specification's
  `execution_trigger` (`explicit` when unset), `automatic_run` is whether no person or external system took part, and
  `on_approval` is `execute` (approving starts the action) or `wait` (someone starts it). Before the run resolves it tells you
  what will happen; after, read it next to the request's `execution_status`.

### The items

Every entry of `items[]` carries `id`, `type`, `behavior`, `title`, `status`, `sub_status`, `message` and `visibility`, and
the leaf items add what applies to their type:

| Field | Holds |
|---|---|
| `status` | `pending`, `latent` (an on-demand item nobody started), `in_progress`, `validating`, `passed`, `failed`, `skipped`, `cancelled`, `timed_out`, `undetermined` (waits on items it depends on) |
| `sub_status` | Why it ended as it did: `not_applicable`, `not_required` (the run approved before it had to run), `not_evaluated` (the run failed first), a manual review that closed the item, `vacuous`, `gate_failed`, or `null` |
| `message` | For a condition, `condition_met` or `condition_not_met` |
| `state` | The stored state. For a condition, `state.details.query` is the query it evaluated |
| `actionable_by_me` | Manual items only: whether **you** could answer it now. It follows the item's rules on who answers, evaluated for the reader's token (here, the identity behind this connection), so two readers can see different values. `false` on a resolved run |
| `resolved_by` | Who answered a manual item, and when |
| `input_values`, `validations`, `validation_states` | The submitted form, the item's validations (`id`, `type`, `message`) and their results |
| `failed_attempt` | Present while an external validation has sent a person's answer back to `pending`: `user_id`, `at`, `intended_status`, `validation_id`, `reason` (`refused` or `dispatch_failed`). The next answer clears it |
| `depends_on`, `applies_when`, `applicability` | What the item waits on, and the decision once taken |
| `output`, `output_total_rows`, `output_invalid` | The typed result an item reported |
| `resource`, `group_id`, `children`, `fan_out` | The resource a per-deployment child stands for, its group, and a group's children and expansion counts |
| `visibility` | `visible` or `hidden`; see "Hidden items" |

What each item type and `behavior` means: `docs/concepts/item-types.md`. In a fan-out child,
another per-deployment item's id names its sibling: the same file, "Reading another item from a child".

**`items_summary`** counts the visible leaf items. A hidden item counts only in `hidden`. `passed`, `failed`, `pending`,
`skipped` and `undetermined` are the buckets; an item in any other status (`cancelled`, `timed_out`, `validating`) counts in
`total` only, so the buckets may not add up to it. `pending` includes `latent` and `in_progress`.

**`first_pending_actionable_by_me`** names the first pending item someone could act on. On the list rows and
the read of one request (`np_read {entity: "approval", id}`) it is computed for the requester; the run read names a pending external item, or a manual item the reader
could answer. "Can I answer this?" is
`docs/operations/manual-approvals.md`'s subject.

The failed gates, with the query they evaluated: `np_list {entity: "approval/checklist", params: {id: 1001}}`; from the
result, take `id`, `title` and `state.details.query` of every entry of `items[]` with `status: "failed"` and
`behavior: "gate"`.

### Hidden items

A specification can declare `visibility: hidden` on an item or a group
(`docs/concepts/item-types.md`, "Visibility"). The run read resolves it for this run, so an agent reads the result instead of re-deriving it:

- Every entry of `items[]`, groups included, carries the effective `visibility`: `visible`, or `hidden` while the item neither
  decides nor holds the run. A hidden gate that failed, or that the open run waits on, arrives `visible`, and so do its ancestor
  groups. `docs/concepts/item-types.md` says when a hidden item shows anyway.
- `items_summary` leaves hidden items out of `total`, every bucket and `first_pending_actionable_by_me`, and counts them in
  `hidden`.
- `specification_snapshot` still carries every item as declared.

The hidden items of a run: from the same run read, take `id`, `type`, `behavior`, `status`, `sub_status` and `depends_on` of
every entry of `items[]` whose `visibility` is `hidden`.

A hidden item is still evaluated, aggregated and audited: its events and logs read as any other item's.

## Composite runs (deployment groups)

A deployment group gated by different checklist actions has one run, with one entry per action. The rules that decide what
blocks the group are in `docs/concepts/modes.md`. The read, from the group's approval,
differs from a single-specification run in these fields:

```jsonc
{
  "id": "crun_0000000000000002",
  "specification_id": null,
  "aggregate_status": "pending_items",
  "specification_snapshot": {
    "id": null, "name": null, "version": null,
    "specifications": [
      {
        "id": "s1",
        "action_id": 2001,
        "specification": { "id": "spec_0000000000000001", "name": "Minimum coverage", "version": 3 },
        "deployment_ids": [501],
        "label": "Minimum coverage (development)",
        "aggregate_status": "resolved",
        "final_outcome": "approve",
        "outcome_reason": null
      },
      {
        "id": "s2",
        "action_id": 2002,
        "specification": { "id": "spec_0000000000000002", "name": "Production gate", "version": 1 },
        "deployment_ids": [502],
        "label": "Production gate (production)",
        "aggregate_status": "pending_items",
        "final_outcome": null,
        "outcome_reason": null
      }
    ],
    "definition": { "items": [ /* the flat view, below */ ] }
  },
  "action_config": {
    "on_checklist_fail": "pending",
    "specifications": [
      { "id": "s1", "on_checklist_fail": "pending" },
      { "id": "s2", "on_checklist_fail": "deny" }
    ]
  }
}
```

- **`specification_snapshot.definition`** is a generated flat view: every entry's top-level items, in entry order. Every item id
  is prefixed `s<n>__` at every depth, and in `depends_on`, `show_results_of`, `children`, `group_id`, the applicability
  references and `items_summary`. Each top-level item, and each child of a top-level fan-out, carries `specification_entry`
  (`"s2"`), `base_title` (the original title) and `title` (`"<base_title> · <label>"`). Group the top-level items by
  `specification_entry` to see one checklist per entry.
- **Use the prefixed id everywhere an item id goes:** `items[]`, events, the item's logs (`s2__coverage_gate`), and
  an answer to an item. An unprefixed or unknown id is refused.
- **An entry's own `aggregate_status`, `final_outcome` and `outcome_reason`** say how that entry stands. An entry the run closed
  before it finished (after another entry's deny, an expiry or a manual review) reads as unfinished, with `final_outcome: null`,
  never as a failed gate.
- **`action_config.on_checklist_fail`** is the effective fail path: the strictest among the entries that failed or are still
  open (among all of them if none is). `specifications[]` lists each entry's own.
- **`execution`** comes from the strictest `execution_trigger` of the entries.
- **The group's approval request has `approval_action_id: null`.** Attribute the run to its specifications through
  `specification_snapshot.specifications`.

## Events

Every run keeps an event trail: what happened to the run and to each of its items, in order.

`needs CLI: reading a run's events` — no tool reads them yet, so no call here reads the event trail. Read the run instead
(`np_list {entity: "approval/checklist", params: {id: 1001}}`).

What the run read already tells without the trail: each item's `status`, `sub_status`, `message` and `state`, who answered a
manual item (`resolved_by`), `failed_attempt`, `validation_states` and `override_metadata`.

A read of the trail is a page, `{ "checklist_run_id", "results": [...], "limit" }`:

- **Events come back oldest first**, ordered by `sequence_number`, which grows by run. So a page of 100 holds the **first** 100.
  The latest events are on the last page: each page starts after the last `sequence_number` of the one before, until a page
  comes back short.
- **`limit`** is the page size. There is no total and no cursor: the page is full when `results` holds `limit` events.
- **A read can be narrowed to some event types**, such as `item.status_changed` and `aggregation.evaluated`. A type that does
  not exist matches nothing.
- **Each event** is `{ sequence_number, event_type, occurred_at, actor, payload }`. `actor` is `user:<id>` for a person,
  `external` for an external system's callback, a `system…` label for the platform, or `null`.
- **Types you will read most:** `checklist.created`, `item.status_changed`, `item.answer_recorded` (a person's answer, with the
  why; a large form arrives as `inputs_digest`, see `docs/concepts/inputs-and-validations.md`), `aggregation.evaluated`, `checklist.aggregated`, `action.outcome_resolved`, `checklist.cancelled`, `checklist.expired`. An external item that timed out is an `item.status_changed` event with `to: timed_out`.
- An event on a composite run names its item with the prefixed id.

## Item logs

For diagnosing one item, especially an `external` one:

`needs CLI: reading an item's logs` — no tool reads them yet, so no call here reads an item's logs. Read the item in the run
instead (`np_list {entity: "approval/checklist", params: {id: 1001}}`): its `status`, `sub_status`, `message` and `state`.

A read of an item's logs is a page, `{ "checklist_run_id", "item_id", "results": [...], "limit" }`, oldest first. Each log is `{ id, item_id, occurred_at, level,
message, details }`.

- **`level`** is `debug`, `info`, `warn` or `error`, and a read can be narrowed to one; another value is a `422`.
- **`limit`** is the page size.
- **Take the item id from `items[].id` of the run read.** On a composite run it is the prefixed id, and an id without its `s<n>__`
  prefix, or one the run does not have, is refused. On any other run an id that is not an item answers `200` with an empty
  list, which reads like an item with no logs.
- **An external item stuck `pending` or `in_progress`:** read its logs for the dispatch result, then its events for
  `item.callback_received`, or its absence.
- **A condition item that failed with an evaluation error:** `state.message` on the run read starts with `evaluation_error:`
  and `state.details.error` carries the message. The logs add timestamps.

## From a run id to its request

The run read carries `approval_request_id`, and every list row carries `checklist_run_id`. A run id alone has no lookup of its own:
list the requests under the NRN (`np_list {entity: "approval", filters: {nrn}}`) and match `checklist.run_id`.
