# Aggregation

How a run turns item states into `aggregate_status` and `final_outcome`. Read this before choosing between the derived
aggregation and your own expression, and when a run resolves differently than you expect.

## The two stages

1. **At creation**, the run evaluates what it can in one step:
   - `condition` items are evaluated against the context snapshot and end `passed` or `failed`;
   - `external` items with `trigger: auto` start `pending` and are dispatched; with `trigger: on_demand` they start `latent`;
   - `manual` items start `pending`;
   - an item whose `applies_when` reads other items starts `undetermined` until those items answer;
   - a group has no state of its own to evaluate: its status comes from its children.

   When that is already enough to decide, the run is born `resolved`.
2. **After every change of an item's state** (a person's answer, an external result, an override, the expiry of the run),
   the run aggregates again.

Item order never matters: conditions evaluate in parallel and asynchronous items wait independently. A group organizes the
list; it never sequences.

## The derived expression

By default the server derives a boolean expression from item `behavior`s and stores it as the specification's
`derived_expression`:

| Items at one level | Expression |
|---|---|
| gates and overrides | `(g1.passed AND g2.passed) OR o1.passed` |
| gates only | `g1.passed AND g2.passed` |
| overrides only | `o1.passed OR o2.passed` |
| neither | `true`: the run approves at once, and saving warns `aggregation.vacuous` |

`informational` items never appear. A group is one term, `<group_id>.passed`; its own status comes from the same rule applied
to its children (all of them, or any when it declares `aggregation: any`).

A term is `<item_id>.<accessor>`, with the accessor one of `passed`, `failed`, `in_progress`, `skipped`, `cancelled`,
`timed_out`. The operators are `AND`, `OR`, `NOT` (any case) and parentheses. The words `and`, `or`, `not`, `true` and `false`
cannot be item ids: see "Keys every item takes" in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`.

Reading `derived_expression` on a created specification is the quickest check that it enforces what you meant.

## A custom expression

Set `aggregation` next to `items` when "all gates, or an override" is not the shape you need:

```json
{
  "aggregation": {
    "type": "expression",
    "expression": "(rfc.passed AND ticket.passed) OR approval.passed"
  },
  "items": [
    { "id": "rfc", "type": "manual", "behavior": "gate", "title": "RFC attached" },
    { "id": "ticket", "type": "manual", "behavior": "gate", "title": "Ticket linked" },
    { "id": "approval", "type": "manual", "behavior": "gate", "title": "Release manager approval" }
  ]
}
```

Leaving `aggregation` out, or `type: derived`, keeps the derived expression. A custom expression is an escape hatch for shapes
the derivation cannot express; prefer the derived one.

With `type: expression`:

- **The expression alone decides.** It holds: the run resolves `approve`. It is definitely false: `fail` with
  `outcome_reason: expression_failed`. Otherwise the run stays `pending_items`, or resolves early when best case and worst
  case agree.
- **Override items lose their effect.** The run never enters `pending_override` and never resolves `approve_with_override`.
  A top-level `behavior: override` item is a plain term: it lets the run pass only where the expression says so. Saving
  returns one warning, `aggregation.expression.override_ignored`, per top-level override item, at
  `definition.items[<i>].behavior`, whether or not the expression names it.
  - To keep what an override does, drop the custom expression. To keep the expression, declare the item `gate` and the
    warning goes away.
- **Ids come from the top level.** The expression may name only top-level item ids. An undeclared id is a save error
  (`aggregation.expression.unknown_id`), as is a syntax error (`aggregation.expression.syntax`) or `type: expression` with no
  `expression` (`aggregation.expression.required`).
- **`derived_expression` stays derived.** The response still carries the expression derived from the items; the run evaluates
  the one in `aggregation`.
- **Groups are unchanged.** A group still takes its status from its children by the derived rule.
- **Hidden items are refused.** `item.visibility.custom_expression`: with no telling which item decides the run, no item may
  declare `visibility: hidden`.

The warning is not an error: the specification saves and the warning rides back in `warnings[]` on that create or update (see
`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`). Which overrides take part at all (top level only) is in "Behaviors" in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`.

## Outcomes

For a run whose items have all answered, derived aggregation gives:

| Some applicable gate did not pass? | An override passed? | `aggregate_status` | `final_outcome` |
|---|---|---|---|
| No | no or yes | `resolved` | `approve` |
| Yes | Yes | `resolved` | `approve_with_override` |
| Yes | No override defined, or none available | `resolved` | `fail` |
| Yes | An override is defined and still open | `pending_override` | none yet |
| Items still open | n/a | `pending_items` | none yet |

- `pending_override` starts once every applicable gate is done and at least one did not pass, while an override item is still
  open. One failed gate is enough; the others need not fail.
- An override that passes resolves the run at that moment, before the remaining gates answer: `approve_with_override` when
  some applicable gate has not passed. If every gate passed, it is `approve`.
- A gate that does not apply (`applies_when` false) is left out of the expression. When every referenced item is not
  applicable the run approves with `outcome_reason: vacuous_not_applicable`.
- The run resolves as soon as the outcome is certain, even with items still open: a failed gate with no override left to wait
  for resolves `fail` without waiting for the rest. Items it never needed close as `skipped` (`not_required` on an approval,
  `not_evaluated` on a fail). An early fail reads `gate_failed` (derived) or `expression_failed` (custom); an early approve has
  no `outcome_reason`, except the rare `short_circuit` below.
- `pending_aggregation` means every item has answered and the outcome is being computed.

`outcome_reason` is a token, not prose. By outcome: `approve` reads `null`, `vacuous`, `vacuous_not_applicable` or `short_circuit`; `approve_with_override`
always `null`; `fail` reads `gate_failed`, `expression_failed`, `short_circuit`, `child_denied`, `requested_manual_review`
or `aggregation_parse_error: …`; `cancelled` reads `approval_cancelled` or `superseded_by_aggregator`; `expired` reads
`expired`. It is `null` while the run is open. On a composite run, an `approve` reads `null` at the run whatever its
entries' reasons.

| `outcome_reason` | Meaning |
|---|---|
| `gate_failed` | Derived aggregation: a gate failed with no override to wait for |
| `expression_failed` | A custom expression came out false |
| `short_circuit` | Rare: the best and the worst case agreed before the items settled, and no other reason applies. The outcome is `approve` or `fail` |
| `vacuous` | The expression is `true`: nothing to check |
| `vacuous_not_applicable` | Every item the expression references does not apply |
| `child_denied` | A deployment group whose child approval was already denied: see `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` |
| `requested_manual_review` | The run failed and went to manual review: see `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` |
| `expired` | The run expired |
| `aggregation_parse_error: …` | The expression did not parse |
| `approval_cancelled` | `cancelled`: the request was cancelled while the run was open; a run that had already resolved keeps its outcome |
| `superseded_by_aggregator` | `cancelled`: a deployment's own run, replaced by its group's run |

Two outcomes bypass aggregation:

- `cancelled`: the request was cancelled while the run was open (`approval_cancelled`), or a deployment's run was replaced by its group's run
  (`superseded_by_aggregator`).
- `expired`: the action's `time_to_reply`, counted from the run's start, ran out before the run settled. The run's
  `final_outcome: expired` can show up later than the request's own `expired`, which reads from its `expires_at`;
  `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md` has what expiry does to the request.

A composite run (a deployment group gated by different checklist actions) aggregates each entry on its own and then combines
them: see `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.
