# Model

The entities of the checklist domain and how they relate, as the API returns them. Read this to know which entity a field
belongs to, what is frozen and when, and which id to use.

```
approval action ──(0..1)──→ checklist specification ──(1..n)── versions
       │
       └── approval request ──(0..1)──→ checklist run ──(1..n)──→ events
                                               └────────(1..n)──→ item logs
```

## Checklist specification

The versioned definition of a checklist: the items, and how their results add up to an outcome. Specifications used to be
called templates; some older material still says so.

| Field | What it holds |
|---|---|
| `id` | Opaque (`spec_…`; specifications created before the rename keep `tmpl_…` ids for good). One id per version |
| `nrn`, `name`, `description` | The scope it is defined at, and its label. A name is used once per NRN |
| `version` | Integer, bumped on each update, per name and NRN |
| `status` | `active`, `inactive` or `deleted` |
| `definition` | `{ items, aggregation?, execution_trigger? }`. `idempotency` and `metadata` are also accepted and nothing reads them. Item contract in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md` |
| `derived_expression` | The boolean expression the server derives from the items: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/aggregation.md` |
| `created_by`, `created_at`, `updated_at` | Who and when |
| `warnings` | Only on the response of a create or an update: what saved but reads wrong. Reads return `[]` |

**A version is immutable.** An update never edits a version. A `PATCH` reads `name`, `description` and `definition` from the body
and creates a new version with the next `version` and a **new id**; the old id stays as it was. Send the name unchanged: a
different one writes a version of that other name. Publishing a version
changes nothing for any action until the action is pointed at the new id, and pointing it back is the rollback.

Run reads also carry `template_id` and `template_snapshot`, dry-run answers `template_snapshot`, and an approval action carries
`checklist_template_id`: they mirror `specification_id`, `specification_snapshot` and `checklist_specification_id` for older
clients. Read the `specification_*` keys.

## Approval action

The approval action says which requests a specification governs: an NRN, an entity, an action and dimensions. It links at most
one specification **by id**, so it runs a specific version. The same action carries `on_checklist_fail`, `time_to_reply` and
`allowed_time_to_execute`. An action links a specification or policies, never both: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.

## Approval request

What a person or a system asked for. It records the `mode` it was evaluated under (`checklist`, `policy` or `manual`), and in
checklist mode it holds at most one run. A deployment whose group is gated by the group's run may have none of its own (its
`/checklist` answers `404` "Checklist run not found") or one cancelled as superseded by the group's: read the group's run. Its reads carry a `checklist` excerpt of that run: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`.

## Checklist run

The checklist as it plays out for one approval request in checklist mode. It is read with
`GET /approval/{id}/checklist`, and it holds:

- **The specification snapshot**: the whole specification as it stood when the run was created (`id`, `name`, `version`,
  `definition`). Editing or replacing the live specification afterwards never changes a run in flight. Per-deployment items
  appear in the snapshot already expanded (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`).
- **The context snapshot**: the context the run evaluated, built once when the request was created and frozen. Conditions
  address it directly, so `build.metadata.coverage` in a query is `build.metadata.coverage` here, with no `context.` root. On
  `scope:write` the `scope` in it is the scope as the request would leave it (the request's changes merged over the stored
  scope), so it does not show what the scope was before; `requested` stays as sent.
- **The state**: `aggregate_status`, `final_outcome`, `outcome_reason`, and one state per item in `items[]`. The run read also
  returns `items_summary`, `action_config`, `execution` and `waiting_on`: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`.

Both snapshots are immutable. Item states, the aggregate and the outcome change as the run advances.

A deployment group gated by different checklist actions has a **composite run**: its request has no action of its own and the
run has no single specification. The run holds one entry per action: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.

## Events and item logs

Two records exist per run, and each answers a different question:

- **Events** are the audit trail. Every state transition (an item evaluated, an external item dispatched, a result received,
  an answer recorded, the aggregation computed, the run resolved) appends one event with a `sequence_number` that grows per
  run, an `event_type`, `occurred_at`, an `actor` and a `payload`. Events are ordered and never edited.
- **Item logs** are diagnostic lines per item, with a `level`, a `message` and `details`. One item often has many, especially an
  external item waiting for its result.

How to read both: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`.

## Ids

Ids are opaque. The skill never parses an id, never orders by one and never rewrites one.

- "Latest" and "newest" come from `created_at` (approval requests, specifications). A specification's versions are also
  numbered by `version`.
- Use ids exactly as the API returned them.
- Item ids are the ones you wrote in the definition, and a composite run adds a prefix: see `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.
