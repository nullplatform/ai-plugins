# Specifications CRUD

Create, read, change and delete checklist specifications (earlier called checklist templates). A specification belongs to an
NRN, and each save of a definition mints a new version with a new id. What a version is and how it relates to actions and runs:
`docs/concepts/model.md`.

Writes (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user
first.

## Pick the path first

| Your organization | Path |
|---|---|
| Manages approvals with Terraform | The `nullplatform_checklist_specification` resource (`needs CLI: terraform apply`; return the HCL for the user to apply). The calls below are for reading and previewing. |
| Does not, or this is a sandbox | The calls below. |
| Manages them with Terraform, and the user explicitly authorizes a manual change | The calls, then record the exception. |

Before creating or changing a specification that your organization manages with Terraform, read
`np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}`.

The resource tracks one `name` at one `nrn`, and `current_version_id` is the version an action links to:

```terraform
resource "nullplatform_checklist_specification" "deployment_review" {
  nrn         = "organization=1:account=2:namespace=3"
  name        = "Deployment review"
  description = "A person signs off production deployments"

  definition = jsonencode({
    execution_trigger = "explicit"
    items = [
      {
        id       = "manual_review"
        type     = "manual"
        title    = "Manual review"
        behavior = "gate"
        severity = "major"
      }
    ]
  })
}
```

- Every change of `definition` or `description` creates a new version. A new version re-links only the actions linked through
  the association resource (`docs/operations/action-association.md`).
- Changing `name` or `nrn` replaces the resource.
- Destroying it deletes every version and fails while an action links to any of them.
- A name once used at an NRN, deleted or not, cannot be created there again.
- Import takes the id of any version, or `<nrn>/<name>`.

Reference: `https://registry.terraform.io/providers/nullplatform/nullplatform/latest/docs/resources/checklist_specification`.

## The flow

1. Draft the items, each with a `title`. Do the name check and the title check ("Titles and names").
2. Check the definition ("Validate"): validating without saving is `needs CLI`, so read the draft against the rules.
3. `np_create {entity: "approval/checklist/specification", body}` ("Create"). Read the `warnings[]` of the answer.
4. Link the specification to an action: `docs/operations/action-association.md`.
5. Dry-run against that action ("Dry-run"). A dry run reads the specification through the action's link, so it comes after
   step 4. To try a specification without governing real requests, link it to an action nothing triggers yet.
6. Trigger a real request and read its run: `docs/operations/runs-inspection.md`.

An update repeats steps 2 to 5: it mints a version, and the action keeps the version it holds until you link the new one.

A definition is a JSON object in the call's `body`. When the user has it as YAML, convert it to JSON yourself; to hand them a
file to keep, return the YAML or the JSON as text.

## Validate

`needs CLI: validating a definition without saving it` — no tool does it yet, so no call here checks a definition without
saving it. In its place:

- **Read the draft against the rules** before every create, and before every update that sends a definition: every item has
  `type`, `behavior` and a non-empty `title`, and the rules that guard each item type are in `docs/concepts/item-types.md`.
  Check every key name against that file: a mistyped key is the one defect only a warning shows.
- **The save is the server's check.** A create or an update that fails validation answers `422` ("Checklist specification
  validation failed") and stores nothing. Its `detail` carries the entries as JSON text, and the body has no `errors` member.
- **A save that passes answers with `warnings[]`**, and the version is stored with them. Fix each with an update, which
  mints a new version, and link only a version that came back with none.
- **Tell the user** the definition was not validated before the save, and that a create that comes back with warnings has
  already taken the name: the fix is its version 2.

A validation takes what a create takes (`nrn`, `name`, `description`, `definition`) and stores nothing. It answers `200` with a verdict for any definition it can read, so read `valid`, not the status.
An NRN the platform cannot parse, such as one with a double colon, is refused before validation with `400` "Illegal NRN
string" and no verdict. A verdict looks like this:

```jsonc
{
  "valid": false,
  "errors": [
    { "rule": "item.title.required", "path": "definition.items[0].title", "message": "item.title is required and must be a non-empty string" }
  ],
  "warnings": [
    { "rule": "item.unknown_key", "path": "definition.items[0].validaton", "message": "'validaton' is not a key of a manual item, so nothing reads it. Did you mean 'validations'? ..." }
  ]
}
```

- Each entry is `{ rule, path, message }`. `path` is the exact location of the problem in the body.
- It also checks `name` (required; a name too long fails `name.max_length`) and `nrn` (`<type>=<id>` pairs joined by single
  colons, such as `organization=1:account=2`).
- What each rule means, and the rules that guard an item type: `docs/concepts/item-types.md`.

### Warnings

Every create and every update answers with `warnings[]`, and so do `validate` and the dry run. Warnings do not stop a save:
the version is stored with them. A specification read carries none.

| Warning | Means |
|---|---|
| `<scope>.unknown_key` | The key is not one of the scope's keys, so nothing reads it. The message names the keys the scope takes and, for a typo, the closest one. |
| `aggregation.expression.override_ignored` | A custom aggregation expression ignores an override item. See `docs/concepts/aggregation.md`. |
| `group.visibility.all_children_hidden` | A visible group whose children are all hidden. See `docs/concepts/item-types.md`. |

- `<scope>` is `definition`, `item`, `external`, `validation`, `validation.external`, `input`, `aggregation` or `idempotency`.
- `path` names the offending key, such as `definition.items[2].children[0].validaton`.
- Treat an `unknown_key` warning as a defect to fix before linking: a misspelled `validations` or `applies_when` is stored and
  silently does nothing.
- Read `warnings[]` in the answer of every save: a save with warnings is still a success.
- An update that sends no definition (a rename, a new description) re-checks the stored one, so its old unknown keys come back
  as warnings.

## List and get

```
np_list {entity: "approval/checklist/specification",
         filters: {nrn: "organization=1:account=2:namespace=3", status: "active", limit: 25}}
np_read {entity: "approval/checklist/specification", id: "spec_0000000000000001"}
```

- `nrn` is required. Without it the API answers `400` ("The checklist specification ID is not valid").
- The list also returns the specifications of the NRN's ancestors, and one row per stored version, each with its `definition`
  and `derived_expression`. Pick a version by `version` and `created_at`, never by id: ids are opaque and not ordered.
- `"name:contains"` matches a case-insensitive substring; there is no exact-name filter. `status` is `active`, `inactive` or
  `deleted`; without it, deleted rows are left out. `limit` sets the page size and `offset` skips rows.
- Every list row carries `associated_actions_count`, the number of actions that link that version (`0` when none): the
  quickest way to find the versions in use before a delete.
- The `np_read` adds `associated_actions[]`, the actions that link this version. The list is a preview and may be
  shorter than `associated_actions_count`, the full count. When it is, unlink one action at a time with the user and read
  again.

```jsonc
{
  "results": [
    {
      "id": "spec_0000000000000001",
      "nrn": "organization=1:account=2:namespace=3",
      "name": "Production deploy gate",
      "description": null,
      "version": 3,
      "status": "active",
      "definition": { "items": [ /* ... */ ] },
      "derived_expression": "...",
      "associated_actions_count": 0,
      "created_by": "7001",
      "created_at": "2026-04-30T12:01:00Z",
      "updated_at": "2026-04-30T12:01:00Z",
      "warnings": []
    }
  ],
  "total": 12,
  "offset": 0,
  "limit": 25
}
```

## Create

```
np_create {entity: "approval/checklist/specification", body: {
  nrn: "organization=1:account=2:namespace=3",
  name: "Production deploy gate",
  description: "Tests and security sign-off; a CAB override.",
  definition: {items: [ /* ... */ ]}
}}
```

- `definition` is a JSON object. `description` is optional: leave the key out when there is none.
- Check the definition first ("Validate"), and stop before the create when it breaks a rule.
- It answers `201` with the new version: server-minted `spec_` id, `version: 1`, `derived_expression`, and the creator taken from
  the connection's token. The API ignores a creator or a version you send, so send neither.
- A name already held at that NRN, by a live or a deleted specification, answers `400` ("A checklist specification with the same
  nrn/name/version already exists"). Do the name check first.

The smallest definition that validates:

```yaml
items:
  - id: tests_passed
    type: condition
    behavior: gate
    title: Tests passed
    query:
      "build.metadata.tests_status": { "$eq": "passed" }
```

Everything else a definition can hold (item types, `behavior`, severity, `execution_trigger`, aggregation, visibility) belongs
to the concepts: before writing a definition, read `docs/concepts/item-types.md`.

## Titles and names

Titles are what people read, shown as written, so an identifier never goes in one: write each as a short phrase in sentence
case, with spaces ("Production deploy gate", "Security team sign-off", "Coverage at least 80%").

| Title | Shown |
|---|---|
| The specification's `name` | The action's checklist on the approvals page; on the run of a deployment group gated by several checklists, after each top-level item's title (`<title> · <name> (<scopes>)`) |
| Every item's `title`, groups included: required (`item.title.required`) | The item in the runner, in the preview before an entity is created, and on the approvals page |
| `group_title` on a `for_each` item | The heading of the group with one child per resource |
| `title` of the properties and options of `inputs.schema` and `output_schema` | The labels of the form fields and of the figures and columns a check shows |

**Identifiers** keep their machine shape (`coverage_gate`), because something names them: item `id`s (the aggregation
expression, `applies_when`, `show_results_of`, the operations on an item), the property keys of `inputs.schema` and `output`,
`validations[].id`, `external.kind`, and `enum` and `const` values.

The `name` is also how a specification is found: every update adds a version under it, so choose it readable at creation.

**The name check** finds every specification that already holds a name at exactly that NRN (the list also returns the NRN's
ancestors, which do not share it). Do it before any create or rename with a new `name`, once as below and once more adding
`status: "deleted"`, since deleted specifications keep their name:

```
np_list {entity: "approval/checklist/specification",
         filters: {nrn: "organization=1:account=2:namespace=3", "name:contains": "Production deploy gate", limit: 200}}
```

From the result, keep the rows whose `nrn` and `name` are exactly the ones you asked for, and take `id`, `version` and
`status` of each. On any match, stop and ask the user for another name. Done when both calls answer without error and no row
matches.

**The title check** finds every title written as one lowercase token, alone or joined by `-` or `_`. Do it on the draft before
creating, and on the specification before editing (the `definition` of the `np_read`): walk the definition at every depth,
collect each `title` and `group_title` that is a string, and keep the ones that match `^[a-z0-9]+([-_][a-z0-9]+)*$`.

For each title it finds, and a `name` of that shape, write the readable form (`coverage_gate` becomes "Coverage gate"). When the
text came from the user or from an existing specification, propose it and let them pick. Done when the check finds nothing,
the name reads as words, and a new name passed the name check.

## Update

```
np_patch {entity: "approval/checklist/specification", id: "spec_0000000000000001",
          body: {definition: {items: [ /* ... */ ]}}}
```

The update reads `name`, `description` and `definition`, and nothing else: a `status` is ignored, so never send one.
To retire a specification, delete it. Send only what changes.

- **A new row, always.** An update never edits a version: it mints a new `spec_` id with `version` one above the highest
  version of that `(nrn, name)`. The old version stays as it was.
- **The action keeps the old id.** Link the new one: `np_create {entity: "approval/action/checklist_specification", params: {action_id}, body: {checklist_specification_id}}` (`docs/operations/action-association.md`).
- **Runs in flight finish on the version they snapshotted**; runs created after the link use the new one.
- **With a definition**, check the new definition first ("Validate"), then update. The validate body, for a user who can
  send it, takes the `nrn` of the specification (`np_read`), and its `name` and `description` unless the update changes
  them.
- **Without one**, the API re-checks the stored definition, and its unknown keys come back as warnings.
- **`name` moves the specification to that name.** On a name nothing at the NRN holds, the new row is version 1. On a held
  one (deleted included), it becomes that name's next version and its latest. Either way the old name keeps its versions, stays
  listed, and the action keeps pointing at the old id. Do the name check first, and rename only with the user's OK.
- **Item ids:** runs already started keep the ids they started with; new runs use the new ones. Avoid renaming ids.
- **Titles** change freely, and runs created from the new version show the new text. Do the title check on the specification
  before editing.

## Delete

```
np_delete {entity: "approval/checklist/specification", id: "spec_0000000000000001"}
```

- It deletes one version, not the name: other versions stay. Success is `204` with an empty body.
- It answers `409` ("Checklist specification is in use by one or more approval actions") while an action links that version. The
  `detail` gives a count; `np_read {entity: "approval/checklist/specification", id}` names the actions in `associated_actions`. Unlink each
  (`docs/operations/action-association.md`), or link them to another version, then delete.
- A deleted version is hidden from the list by default and cannot be linked. Runs already started keep their snapshot.
- Delete only when the user asks, and only after reading `associated_actions`.

## Dry-run

```
np_create {entity: "approval/dry-run", body: {
  nrn: "organization=1:account=2:namespace=3",
  action: "deployment:create",
  approval_mode: "checklist",
  context: {build: {metadata: {tests_status: "failed"}}}
}}
```

`context` is the context the preview evaluates, here one that fails the smallest definition's gate.

A dry run previews the run a real request would get, and creates nothing. It is still an `np_create`: it goes through only
if this connection's token allows it.

- **It resolves the action, then its specification.** There is no dry run by specification id: the preview is for the action
  that `nrn`, `action` and `dimensions` (and `entity` when you send it) match, with the version that action links. Link first.
- **`dimensions`** is a flat JSON object of string values, such as `{"environment": "production"}`; a nested value never matches. The API takes the action whose stored
  dimensions are all among the ones you send. Without it, only an action with no dimensions matches, so an action scoped by
  dimensions cannot be previewed until you send them.
- **`approval_mode`** is `auto`, `checklist` or `policy`. Send `checklist` unless you mean another (the API's, without the
  key, is `auto`). `auto` uses the checklist when the action has one. `policy` previews the action's policies even when a
  specification is linked; only a real create refuses it. `checklist` answers `400` ("The requested approval_mode='checklist'
  could not be honoured") when no action matches, or the action has no specification, instead of falling back silently:
  that is what you want when you are testing the wiring. The "no checklist" answer (no policies, `action: approve`) comes
  only with `auto` or `policy`.
- **`context`** is a JSON object. A checklist preview evaluates exactly that document and looks
  nothing up, so you can test a threshold from both sides without building a failing artifact. Two group cases differ: a composite
  run's preview builds the group's context when the document has no `deployments[]`, and a group gated by one checklist action
  cuts the document's `deployments[]` to the deployments that action gates. A `policy` preview, or `auto` on an action with no
  specification, ignores the document and builds its own from the entity: send `entity_id`, an integer (this flow sends no `requested`), or the
  preview fails. Paths are the bare context catalog, with no
  `context.` prefix.
- **A deployment group** with an action of its own previews as that action. One gated by its children's actions needs
  `entity: "deployment_group"` and `entity_id: <id>`: the id is how the API finds the children. Without it no action matches, so
  `checklist` mode answers `400` as above, and `auto` or `policy` shows no checklist for the group. A group gated by several checklist
  actions previews as the composite run it would get (under `policy`, no checklist).
- **To preview one entry of a composite run**, dry-run that entry's action (`action_id` in
  `specification_snapshot.specifications[]` of the run read) against the run's `context_snapshot` cut to the entry's
  `deployment_ids`:
  1. `np_list {entity: "approval/checklist", params: {id: 1001}}`. From the result, take the entry of
     `specification_snapshot.specifications[]` whose `id` is the one you want (`s2`): its `action_id` and its `deployment_ids`.
  2. Build the context from `context_snapshot`: keep in `deployments` only the entries whose `id` is one of those
     `deployment_ids` (compare them as strings). When `deployment_group.deployments` is an array, cut it the same way and,
     when `deployment_group.deployments_amount` is there, set it to the number of deployments you kept.
  3. `np_read {entity: "approval/action", id: 2002}`. From the result, take `nrn`, `action` and `dimensions`, and send them
     with that context in the dry run.
- **A dry run that hits `needs_for_each`** (a context that names a `deployment_group` without `deployments[]`) predicts that
  item `failed`, and a failed gate sends the run down the fail path. Add `deployments[]` to the context, one entry per
  deployment with its `scope`.

The answer:

```jsonc
{
  "mode": "checklist",
  "specification_snapshot": { "id": "spec_0000000000000001", "name": "Production deploy gate", "version": 3 },
  "preview": {
    "items": [
      { "id": "tests_passed", "type": "condition", "behavior": "gate", "predicted_status": "failed", "would_run": true, "message": "condition_not_met" },
      { "id": "security_signoff", "type": "manual", "behavior": "gate", "predicted_status": "pending", "would_pend_for_user": true }
    ],
    "aggregate_prediction": { "best_case": "fail", "worst_case": "fail", "status": "resolved" }
  },
  "warnings": []
}
```

- Conditions are evaluated, so their `predicted_status` is the real verdict. Manual items come back `pending` with
  `would_pend_for_user`; an `on_demand` external comes back `latent`; an `auto` external is dispatched only when it declares
  `dry_run_safe: true`.
- `aggregate_prediction.best_case` says whether the request can be approved at all. When it equals `worst_case`, the outcome is
  already decided.
- `warnings` repeats the stored definition's unknown keys.
- The answer repeats `specification_snapshot` as `template_snapshot` for older clients. Read `specification_snapshot`.
