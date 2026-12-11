# Item types and behaviors

The contract of a specification's `items`. Read this before writing or changing a definition, and when a save answers `422` or
returns `warnings[]`.

Each item answers two questions:

- its **type** says how it resolves: `condition` (evaluated by the platform), `manual` (a person), `external` (one of your
  systems) or `group` (nests other items);
- its **behavior** says what its result does to the run: `gate`, `informational` or `override`.

## Keys every item takes

| Key | Rule |
|---|---|
| `id` | Required. Matches `^[a-z][a-z0-9_]{0,63}$`. Unique among its siblings (keep it unique across the whole specification: the expression and `applies_when` address ids globally) |
| `type` | Required: `condition`, `manual`, `external` or `group` |
| `behavior` | Required: `gate`, `informational` or `override` |
| `title` | Required, non-empty. What people read in the list. Wording rules: "Titles and names" in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md` |
| `description` | Markdown shown under the title. Write guidance for someone without your context |
| `severity` | `critical`, `major`, `minor` or `info`. It changes how the item is presented and reported, never the outcome |
| `visibility` | `visible` (default) or `hidden`: see "Visibility" |
| `applies_when` | A query that decides whether the item is part of the run: see "Applies when" |

**Reserved ids.** Never use `and`, `or`, `not`, `true` or `false` as an id. The aggregation grammar claims them, so `or.passed`
cannot parse and every run would resolve `fail` with `aggregation_parse_error`. Saving refuses them with `item.id.reserved`.
`nor` is free.

Keys the contract does not name are stored and ignored, and the save returns a warning: see "Unknown keys".

## Types

### `condition`

Evaluated automatically against the context snapshot with a required `query`: a mongo-like filter document, the same language
and the same field paths policies use.

- Operators include `$eq`, `$gt`, `$gte`, `$lt`, `$lte`, `$in`, `$and`, `$or` and `$nor`.
- The result is `passed` or `failed`, decided once when the run is created. An item whose `applies_when` reads other items is
  decided once, after they answer.
- `query` must be a non-empty object: `condition.query.required`, `condition.query.type`.
- The fields `evaluator`, `mode` and `expression` (string expressions) were removed and are refused:
  `condition.evaluator.removed`, `condition.mode.removed`, `condition.expression.removed`.

**Paths carry no `context.` prefix.** Write `build.metadata.coverage`, never `context.build.metadata.coverage`. Saving refuses a
`context.`-rooted key with `condition.query.context_rooted_path` (and `item.applies_when.context_rooted_path` in `applies_when`)
and names the corrected path. The prefix goes in keys that name a field, and the check recurses into `$and`, `$or` and `$nor`
branches. Operators and values stay as they are, and `$elemMatch` sub-paths are relative to their field.

Compare the field you mean: `build.metadata.coverage` holds an object, so `{ "$gte": 80 }` on it never matches. Address
`build.metadata.coverage.lines.percent`. What the context holds per action: the approvals documentation for policies. On
`scope:write` the `scope` is the scope as the request would leave it: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md`.

A condition may also show what it read: see "Show results in the runner".

### `manual`

Waits for a person. The item stays `pending` until someone answers, and the answer is recorded with their identity and
comment. Keys:

- `description`: guidance for the signer.
- `require_comment`: `true` makes a comment mandatory on approving and on rejecting.
- `inputs`: a JSON Schema form the signer fills in.
- `validations`: rules (or external checks) on the answer. They decide who may answer.
- `show_results_of`: see "Show results in the runner".

Who may answer, the form, the rules and the external validations: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`. Answering,
rejecting and withdrawing: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`.

### `external`

Delegates the check to one of your systems. The platform dispatches an event carrying the item's `kind` and `inputs`, and
waits for the system to report the result; a workflow subscribed to the same `kind` is the usual consumer.

| Key under `external` | Rule |
|---|---|
| `kind` | Required, a string. The name notification channels route on |
| `trigger` | `auto` (dispatched when the run starts) or `on_demand` (the item sits `latent` until the requester starts it from the run). Choose `on_demand` for checks that cost real time or money |
| `timeout_seconds` | A positive number: how long to wait for the result, counted from the dispatch (for `on_demand`, from the activation). Without a result the item ends `timed_out`, which blocks like a failure |
| `inputs` | An object sent to the executor. `{{ … }}` placeholders resolve against the context and **keep the `context.` prefix**: `{{ context.release.id }}`. That value is the payload you send, not a query |
| `output_schema` | A JSON Schema of the `output` the result may carry: see "Show results in the runner" |
| `dry_run_safe` | `true` lets a dry run dispatch the item |

- Transport keys are refused: `channel`, `url`, `method`, `headers` and `body` fail with `external.shape.deprecated`. A missing
  `kind` fails with `external.kind.required`.
- The result is `passed` or `failed` and may carry an `output`, a JSON object of up to 64 KB that other items can read. With an
  `output_schema`, a `passed` result must send an `output` that validates; a `failed` one may omit it. An `output` that does not
  validate is refused with `422` and the item stays where it was.

### `group`

Holds other items in `children`; groups nest. A group organizes the list: it never sequences, and its status comes from its
children.

- `aggregation` is `all` (default: every child must pass) or `any` (one is enough).
- A group with `aggregation: any` cannot have an `override` child: saving refuses it with `group.aggregation.any_with_override`.
- A group cannot declare `for_each`; its children can. Its `applies_when` cannot read other items
  (`item.applies_when.ref.on_group`).
- `show_results_of` shows other items' results in its header.

## Behaviors

| Behavior | Effect on the run |
|---|---|
| `gate` | Blocks when it fails. The run cannot approve normally while a gate fails |
| `informational` | Reports and never blocks, whatever the result. Use it more than you expect: a scan report costs nothing and cannot stall a run |
| `override` | Matters once a gate has failed. Approving it lets the run through |

### `override`

An override is a deliberate, attributable decision to ship past a failed gate. Name the circumstances in its `description`, and
say who may grant it with `validations`: an override with none on the `actor` can be approved by anyone who can read the request,
the requester included.

- **One failed gate is enough.** The derived expression is `(g1 AND g2) OR o1`: any gate that does not pass makes the override
  relevant, and the others need not fail. What the run does then: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/aggregation.md`.
- **Only top-level overrides count.** The run reads overrides at the top level of `items`. An override nested in a group never
  makes the run `pending_override` or `approve_with_override`.
  - Inside a group with `aggregation: any`, an override child is a save error (`group.aggregation.any_with_override`).
  - Inside a group with `aggregation: all` (or none), the override is an OR term of the group's own expression: an approved
    override passes the group even when a sibling gate has not, and the run reads that group as one passed term.
  - An override whose `applies_when` reads other items and sits below the first level saves with the warning
    `item.applies_when.override.nested`.
  - To give the run override semantics, declare the override at the top level.
- **A custom aggregation expression ignores overrides.** See `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/aggregation.md`.
- A hidden override is refused: `item.visibility.override`.

### `informational` levels

A level whose children are all `informational` (a group with no `gate` or `override` child, or an `informational` item that runs
once per deployment) derives `passed` before its children run. So:

- An `applies_when` that reads the level's `status` (`run.items.<level>.status`) waits until every child is done (a terminal
  status, `cancelled`, or `latent`) and then reads `passed`, whatever they returned (`skipped` where the level does not apply).
- A validation rule, or the inputs of an external validation, reads the status as it is, without waiting.
- Saving warns `item.applies_when.ref.status.vacuous_level` when such a condition holds with neither `passed` nor `skipped`.
- To act on the children's result, make the level a `gate` or reference one of its children.

## Applies when

`applies_when` is a query in the same language and with the same addressing as a condition (no `context.` prefix; a
`context.`-rooted key is refused with `item.applies_when.context_rooted_path`). Any item or group takes it, and it decides
whether the item is part of the run:

```json
{
  "items": [
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security sign-off",
      "applies_when": { "scope.dimensions.environment": "production" }
    }
  ]
}
```

An item that does not apply is marked `skipped` with `sub_status: not_applicable`, takes no part in the outcome and never
blocks. One specification then serves several environments.

### Depend on another item

`applies_when` may also read other items, so an item joins only after they answer. Reference `run.items.<id>.status`, or
`run.items.<id>.output.<path>` for the `output` an `external` item reported.

- Until the items it reads finish, the dependent is `undetermined`. It blocks the run, and nobody can act on it.
- A dependent is decided once: it joins the run or is skipped as not applicable. One that was skipped reopens when an item it
  reads gets a new answer (a retry, a corrected sign-off).
- Compare `status` only with final values: `passed`, `failed`, `timed_out` or `skipped`
  (`item.applies_when.ref.status.non_terminal`).
- A reference takes no negation: `$ne`, `$nin`, `$not`, `$nor`, `$exists: false` and `null` are refused
  (`item.applies_when.ref.negation`). List the values you expect, for example `{ "$in": ["failed", "timed_out"] }`.
- Only `external` items report an output (`item.applies_when.ref.output.non_external`). Declare `external.output_schema` on
  the item you read, or saving warns `item.applies_when.output.no_schema`: a typo in the path silently skips the dependent.
- An item cannot reference itself, its ancestor group, or an undeclared id (`item.applies_when.ref.self_reference`,
  `.ancestor_reference`, `.unknown_item`), and the references cannot form a cycle (`applies_when.cycle`). A group's own
  `applies_when` cannot reference items.
- Saving warns `group.applies_when.no_unconditional_branch` when every gate of a level is conditioned on one item's value: an
  unexpected value leaves nothing to activate, and the level is discarded.

## One item per deployment

A run that gates a deployment group has no single `deployment`, `scope`, `deployment_strategy` or `previous_release`: its
context carries `deployment_group` and `deployments[]`. On such a run:

- A `condition`, `external` or `manual` item that reads `deployment.*`, `scope.*`, `deployment_strategy.*` or
  `previous_release.*` runs **once per deployment**, at any depth. The reads that count are the item's `query`,
  `applies_when`, `external.inputs`, a condition's `output`, and its `validations` (a rule or an external validation's inputs).
  Titles and descriptions do not count.
- An item that reads the `output` of an item that runs once per deployment runs once per deployment too, in its `applies_when`,
  a rule or an external validation's `inputs`, and so on transitively.
- An item that reads only what the group shares (`release.*`, `build.*`, `application.*`, `deployment_group.*`) runs once.
  Reading another such item's `status` reads the group's status, not one child's.
- An item that declares `for_each: deployments` expands the same way. It may also set `aggregation` (`all` or `any`),
  `group_title` and `group_description`. The inferred expansion always aggregates with `all`.
- A single deploy is unchanged, and so is a deployment run: they never expand.
- A group whose deployments are gated by different checklist actions expands inside each entry, over that entry's deployments
  only: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.

```json
{
  "items": [
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security sign-off for {{ scope.name }}",
      "applies_when": { "scope.dimensions.environment": "production" }
    }
  ]
}
```

In the run, `security_signoff` becomes a group, with one child per deployment it applies to:

```text
security_signoff           type group, aggregation all, fan_out { source: deployments, total: 2, applicable: 1 }
  security_signoff__501    type manual, resource { type: deployment, id: 501, label: <the scope's name> }
```

- The group keeps the item's id, `behavior`, `severity` and `visibility`. Each child is `<id>__<deploymentId>` (lowercase, with
  every character outside `a-z0-9_` replaced by `_`) and has that deployment's `deployment`, `scope`, `deployment_strategy`
  and `previous_release` mounted: a `condition` evaluates against them, an `external` dispatches once per child, a `manual`
  asks for one sign-off per child and validates against its deployment. A title with placeholders renders per child.
- On a composite run every id carries the entry prefix too: `s1__security_signoff` and `s1__security_signoff__501`.
- Dispatch, results, answers and retries address each **child** by its own id. The group's id is not answerable: sign the
  children (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`).
- The snapshot does not mark which groups were expanded. Compare it with the specification's `definition`.
- A dry run predicts such an item flat, against the group's context, without expanding it, so a preview can approve where the
  run fails.

What follows:

- An `applies_when` that reads only the context is decided per deployment, and the children drop it. With the example above,
  only production deployments get a child. When it matches none, the group is born `skipped` / `not_applicable` and never
  blocks.
- An `applies_when` that reads other items (`run.items.*`) is decided per child. A deployment gets no child only when the
  context alone answers `false`. Each child is born `undetermined` with `depends_on` and is decided once its predicate can be
  answered.
- The group passes when every child that applies passes. A child its `applies_when` discarded does not count. When every child
  of a `gate` or `override` group is discarded, the group is `skipped` as not applicable, and comes back if one of them is
  reopened. An `informational` group stays `passed`.
- An `override` item that only reads the deployment (inferred fan-out) becomes an `override` group whose children are
  `gate`s: it is granted once every child that applies is signed, and never with no children. One sign-off cannot grant it for
  the whole group.
- An `override` item that declares `for_each` keeps its children as `override`s, and override children are ORed: one sign-off
  grants the whole group. Leave `for_each` off an override that must be signed per deployment.
- A deployment whose scope has no approval action gets no child.

### Reading another item from a child

A child reads another per-deployment item through its **sibling**: that item's child for the same deployment. This holds in its
`applies_when`, in a `validations[].rule` (as a key or as a `$`-value) and in the `inputs` of an external validation.

| The reader | reads `run.items.<x>.*`, where `<x>`… | and gets |
|---|---|---|
| a child | runs once per deployment and has a child for this deployment | that child: its `status`, `resolved_by` and `output` |
| a child | runs once per deployment and has no child for this deployment | an item that does not apply: `status` `skipped`, no `output` |
| a child | runs once, or is an authored `group` | `<x>` as it is |
| an item that runs once | runs once per deployment | the group's status, derived from its children |

With no sibling:

- `{"run.items.<x>.status": "passed"}` is false, and `{"run.items.<x>.status": {"$in": ["passed", "skipped"]}}` is true.
- An `output` path is false in an `applies_when` and as the key of a rule, does not resolve as a `$`-value (the rule fails with
  `rule references unresolved path`), and renders `""` in an `inputs` placeholder.
- The child does not wait for it.

Each child records the sibling it resolved in `siblings: { <x>: <child id> | null }`, and its `applies_when` names the sibling
(`run.items.change_analysis.status` becomes `run.items.change_analysis__501.status`).

### What saving checks

The validator sees no deployment group and checks only what is declared:

- An item that declares `for_each` may reference other items in its `applies_when`.
- An item that reads the `output` of an item that **declares** `for_each` must declare the same `for_each`, so each child reads
  its sibling's output: `422` with `item.applies_when.ref.output.on_for_each`, or `item.validations.ref.output.on_for_each`
  for a rule or an external validation's inputs. Reading `status` needs nothing, and an item that only infers its fan-out
  raises nothing.

### An item born `needs_for_each`

A run whose context names a `deployment_group` but carries no `deployments[]` array can hold an item born `failed` with
`message: needs_for_each`. Only older runs, and a dry run given a context without `deployments[]`, can hold one: no retry or
answer moves it, and a new run evaluates the item per deployment. A `gate` born this way makes the run fail.

- For a dry run, add `deployments[]` to the context file, one entry per deployment with its `scope`, and run it again.
- Leave the specification as it is, whatever `details.markdown` proposes.

## Show results in the runner

These keys change what the runner shows. They never change what decides the run or who may answer.

### `output` and `output_schema` on a condition

A condition may show values it read from the context. `output` maps each name to exactly one `{{ path }}` placeholder, read from
the same context as `query` (no `context.` prefix, and no `run`, `actor` or `inputs` root: a run has none of them when it is
created). `output_schema` is a JSON Schema describing each value and how the runner draws it; it is required when `output` is
present, and every output name must be one of its `properties`.

- A value keeps the type it has in the context. A path the context lacks is left out; `null` stays `null`.
- A value that does not validate against the schema is dropped, named in the item's `output_invalid` and in an
  `item.output_invalid` event. It never changes the condition's status.
- Rules refused on save: `condition.output.type`, `condition.output.placeholder`, `condition.output.context_rooted_path`,
  `condition.output.root`, `condition.output.undeclared`, `condition.output_schema.required`, `condition.output_schema.type`,
  `condition.output_schema.invalid`.
- `applies_when` can read only an `external` item's output, never a condition's.

### `x-display`

An `x-display` annotation on a **top-level property** of an `output_schema` (a condition's, or `external.output_schema`) gives
that property a role in the runner. A role anywhere else, nested or under `items` or `$ref`, is refused.

| Role | Written as | Rules |
|---|---|---|
| `figure` | `"figure"` or `{ "as": "figure", "empty": [0], "order": 1 }` | A headline number, drawn with the property's `title`. `empty` lists values drawn as empty (`0` as `--`); each must be a value the property's type takes. `order` is an integer from 0: figures draw by order, then by name |
| `link` | `"link"` | On a string property: its value is the https URL the item links to. Only an https URL passes in a result's `output` |
| `list` | `"list"` | On an array of strings: drawn in order on one line |
| `table` | `{ "as": "table", "columns": [...] }` | On an array of objects written in place (not through `$ref`): one row per object |

- A table column is a dotted path through `properties` to a scalar the `items` schema declares (string, number, integer or
  boolean), headed by that leaf's `title`, each path once. A column may be `{ "path": "...", "link": "..." }`: the cell opens
  the https URL its row holds at `link`.
- A table keeps only its first rows, trimmed to the leaves `items` declares. When it kept fewer than it had, the item says how
  many in `output_total_rows`.
- A name that is no role, an option a role does not take, or a role on a property that cannot hold it fails the save as
  `external.output_schema.invalid` (`condition.output_schema.invalid` on a condition). The message is the `x-display` text: it is
  not a schema bug.
- On a condition, a table row that does not validate is left out alone and named in `output_invalid` by index. On an external
  item's result it is a `422`.
- A retry clears `output`, `output_total_rows` and `output_invalid` together with the item's `details`.

### `show_results_of`

A `manual` item or a `group` may list the ids of items whose results it shows (status, message, `x-display` output and retry): a
non-empty list of unique ids.

```json
{
  "items": [
    {
      "id": "security_scan",
      "type": "external",
      "behavior": "informational",
      "title": "Security scan",
      "external": {
        "kind": "security-scan",
        "trigger": "auto",
        "timeout_seconds": 600,
        "output_schema": {
          "type": "object",
          "required": ["critical"],
          "properties": {
            "critical": { "type": "integer", "title": "Critical findings", "x-display": { "as": "figure", "empty": [0] } },
            "report_url": { "type": "string", "title": "Report", "x-display": "link" },
            "findings": {
              "type": "array",
              "title": "Findings",
              "x-display": { "as": "table", "columns": ["severity", { "path": "package.name", "link": "package.homepage" }] },
              "items": {
                "type": "object",
                "properties": {
                  "severity": { "type": "string", "title": "Severity" },
                  "package": {
                    "type": "object",
                    "properties": { "name": { "type": "string", "title": "Package" }, "homepage": { "type": "string" } }
                  }
                }
              }
            }
          }
        }
      }
    },
    { "id": "security_review", "type": "manual", "behavior": "gate", "title": "Security review", "show_results_of": ["security_scan"] }
  ]
}
```

- Refused on save: an empty or non-list value (`item.show_results_of.type`), a repeated id (`.duplicate`), an undeclared id
  (`.unknown_item`), the item itself (`.self_reference`), and a group's id (`.group`: list the items inside it).
- On any other type the key is an unknown-key warning.
- A hidden item that a shown manual or group lists stays hidden, while it runs and after it ended: the item that lists it shows
  its state, results and retry in its place.

## Visibility

`visibility: hidden` keeps an item out of the runner without taking it out of the run: it is evaluated, aggregated, audited and
notified like any other. Any item takes it, groups and `for_each` items included; absent or `null` reads `visible`, and the API
never writes the default. A hidden group hides its whole branch; a hidden `for_each` item hides its group and every child.

A hidden item **shows anyway** while it decides or holds the run, so nothing out of sight can deny a request, let it through or
keep it waiting:

- **It decided.** A gate that ended without passing (`failed`, `timed_out`, `cancelled` or `skipped`) shows, even when an
  override then let the run through. Under a hidden `any` group the group decides, not its children.
- **It holds the run.** A gate still open (`pending`, `in_progress`, `validating`, `undetermined`, `latent`) shows while the run
  is unresolved, also during a retry. Exception: an item that waits only on other open items that are all visible stays hidden;
  if any is hidden, or it waits on nothing open, it shows.
- **A closure reveals nothing.** These stay hidden: an item that did not apply, one the resolved run never needed (`not_required`
  or `not_evaluated`), what a manual review swept, and what a cancellation or expiry swept as
  `cancelled`. A gate that failed before the run was cancelled or expired stays visible.
- **An `informational` item never shows.**
- A hidden item that a shown manual or group lists in `show_results_of` stays hidden.

A revealed item brings its ancestor groups; in a fan-out it brings the group and every child. A hidden `any` group that ended
without passing, or that the open run waits on, shows with the children that neither passed nor closed; once it passed, its
children stay hidden.

Visibility is not access control: the specification, the snapshot, events and logs show a hidden item to anyone who can read
the request.

**What the API returns.** The run read gives every entry of `items[]` its effective `visibility`. `items_summary`, on the run
read and under `checklist` on approval reads, leaves hidden items out of `total`, every bucket and
`first_pending_actionable_by_me`, and counts them in `hidden`. A dry run adds `visibility` to every entry of `policies[]`.
`specification_snapshot` carries every item as declared. The run reads `visibility` from its snapshot, so changing it takes a new
version pointed at by the action; older runs show every item.

**What saving refuses.** A hidden item must not wait on a person or decide the run unseen:

| Rule | Kind | When |
|---|---|---|
| `item.visibility.invalid` | error | A value other than `visible` or `hidden` (uppercase and booleans included) |
| `item.visibility.needs_user` | error | A hidden `manual` item, or an `on_demand` external, hidden by itself or by a group above it |
| `item.visibility.override` | error | A hidden item with `behavior: override`, groups included |
| `item.visibility.unsafe_ancestor` | error | An item that declares `hidden` inside a visible `any` group or an override. Hiding the whole `any` group is valid |
| `item.visibility.custom_expression` | error | An item that declares `hidden` in a specification with `aggregation.type: expression` |
| `group.visibility.all_children_hidden` | warning | A visible group whose children all declare `hidden`: the runner would draw it empty |

Errors come back as `422` "Checklist specification validation failed", each in `errors[]` with its rule; the warning saves and rides back in `warnings[]`.

Use it for:

- **A data provider** that only feeds other items' `applies_when`. Make it `informational`: a hidden `gate` shows while it runs,
  because it holds the run. A hidden provider also fails out of sight: when it fails without an `output`, its dependents are
  skipped and nothing in the list says why.
- **A silent audit** recorded on every run and read later from events. Make it `informational`.
- **Shadow mode**: ship a new check `informational` and hidden, measure it, then promote it.
- **An auxiliary gate** that exists so a rejection fails the run, such as one whose `applies_when` reads
  `run.items.<approval>.status` and applies only when that approval is rejected.

```json
{
  "items": [
    {
      "id": "coverage_90_shadow",
      "type": "condition",
      "behavior": "informational",
      "visibility": "hidden",
      "title": "Coverage at least 90% (shadow)",
      "query": { "build.metadata.coverage.lines.percent": { "$gte": 90 } }
    },
    {
      "id": "release_checks",
      "type": "group",
      "behavior": "gate",
      "visibility": "hidden",
      "title": "Release checks",
      "children": [
        { "id": "tests_passed", "type": "condition", "behavior": "gate", "title": "Tests passed", "query": { "build.metadata.tests_status": "passed" } }
      ]
    }
  ]
}
```

## Unknown keys

A key the contract does not name is stored, read by nothing, and reported in `warnings[]` as `<scope>.unknown_key` with the
exact key in `path` and a "did you mean" hint when one is close. The scopes are `definition`, `item`, `external`, `validation`,
`validation.external`, `input`, `aggregation` and `idempotency` (a definition key the run ignores: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md`). A typo such as `validaton` or `aplies_when` therefore saves
cleanly and silently changes behavior: read `warnings[]` after every create and update. Keys that have their own rule, such as
`external.url`, are errors instead. How warnings come back: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`.

## A complete definition

```json
{
  "items": [
    {
      "id": "coverage_gate",
      "type": "condition",
      "behavior": "gate",
      "severity": "major",
      "title": "Coverage above 80%",
      "query": { "build.metadata.coverage.lines.percent": { "$gt": 80 } }
    },
    {
      "id": "security_signoff",
      "type": "manual",
      "behavior": "gate",
      "title": "Security team sign-off",
      "description": "Required for releases touching auth surfaces.",
      "require_comment": true
    },
    {
      "id": "snyk_report",
      "type": "external",
      "behavior": "informational",
      "title": "Snyk report",
      "external": {
        "kind": "snyk-report",
        "trigger": "auto",
        "timeout_seconds": 300,
        "inputs": { "release_id": "{{ context.release.id }}" }
      }
    },
    {
      "id": "cab_override",
      "type": "manual",
      "behavior": "override",
      "title": "CAB emergency override",
      "description": "Use only when a blocking gate is misconfigured and a release must ship now.",
      "validations": [
        {
          "id": "four_eyes",
          "message": "Someone other than the requester must confirm.",
          "rule": { "actor.user_id": { "$ne": "$approval.requested_by" } }
        }
      ]
    },
    {
      "id": "pre_deploy_checks",
      "type": "group",
      "behavior": "gate",
      "title": "Pre-deploy checks",
      "children": [
        {
          "id": "tests_passed",
          "type": "condition",
          "behavior": "gate",
          "title": "Tests passed",
          "query": { "build.metadata.tests_status": { "$eq": "passed" } }
        },
        {
          "id": "lint_clean",
          "type": "condition",
          "behavior": "gate",
          "title": "No lint errors",
          "query": { "build.metadata.lint_errors": { "$eq": 0 } }
        }
      ]
    }
  ]
}
```

`validate` this definition before the first create: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`.
