# Linking a specification to an action

An approval action decides its requests with a checklist or with policies, never both. The link is the action's
`checklist_specification_id`: the version of a specification the action evaluates. A request evaluates the version the action
holds when the request starts.

Writes (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user
first: a link changes the live gate for every new request on the action.

## Pick the path first

Before creating or changing an association that your organization manages with Terraform, read
`np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}`.

| Your organization | Path |
|---|---|
| Manages approvals with Terraform | The `nullplatform_approval_action_checklist_specification_association` resource (`needs CLI: terraform apply`; return the HCL for the user to apply). |
| Does not, or this is a sandbox | The calls below. |
| Has an action that still runs on policies | Not an operation of this skill: `docs/concepts/modes.md`, "One action, one mode", says what to do. |

```terraform
resource "nullplatform_approval_action_checklist_specification_association" "deployment_create" {
  approval_action_id         = nullplatform_approval_action.deployment_create.id
  checklist_specification_id = nullplatform_checklist_specification.deployment_review.current_version_id

  timeouts {
    create = "2m"
  }
}
```

- One link per action, and only once the action has no live policy associations: the create waits for them to go, up to
  `timeouts.create` (default `1m`).
- Pointing `checklist_specification_id` at the specification's `current_version_id` makes a new version re-link the action in
  place.
- An action already linked to another version is not taken over: import the link, by the action's id.
- Removing the resource unlinks the action.
- `on_checklist_fail` is an argument of `nullplatform_approval_action`, which also reads the linked version back in
  `checklist_specification_id`.

Reference: `https://registry.terraform.io/providers/nullplatform/nullplatform/latest/docs/resources/approval_action_checklist_specification_association`.

## Link

```
np_create {entity: "approval/action/checklist_specification", params: {action_id: 2001},
           body: {checklist_specification_id: "spec_0000000000000001"}}
```

It answers `200`:

```jsonc
{
  "id": 2001,
  "nrn": "organization=1:account=2:namespace=3",
  "entity": "deployment",
  "action": "deployment:create",
  "checklist_specification_id": "spec_0000000000000001"
}
```

The link answer and every read of the action repeat `checklist_specification_id` as `checklist_template_id` for older clients.
Read the `checklist_specification_id` one.

What the call does, in order:

1. Refuses with `409` while the action has policies attached.
2. Refuses with `404` when the specification does not exist or is deleted.
3. Writes the link. **It replaces any specification already linked**, with no warning.
4. Sets `on_checklist_fail` when the action has none: `pending`, or `deny` when the action's `on_policy_fail` is `deny`. It never
   overwrites a value that is set. `docs/concepts/modes.md` says what each value does.

Runs already started are unaffected: they evaluate the snapshot they took. The next request uses the new version, so a clean
cutover is a link made ahead of time.

After linking, dry-run it (`docs/operations/specifications-crud.md`, "Dry-run").

### Errors

Match an error on its status and title (`docs/operations/troubleshooting.md` says how a body reads).

| Status | Title | Cause | Fix |
|---|---|---|---|
| `409` | "Approval action already has policies; cannot also assign a checklist specification" | The action still has policies. `detail` says how many. | Terraform guide or the nullplatform team, per the table above. |
| `404` | "Checklist specification not found" | The specification does not exist, or is deleted. | Read it with `np_read {entity: "approval/checklist/specification", id}`; create a new one. |
| `400` | "The checklist specification ID is not valid" | `checklist_specification_id` is missing or not a string. | Send the id of a version. |

The reverse also holds: attaching a policy to an action that holds a checklist answers `409`.

## Unlink

```
np_delete {entity: "approval/action/checklist_specification", params: {action_id: 2001}}
```

- It answers `204` with no body, whether or not a specification was linked.
- Runs already started keep their snapshot.
- With no policies on the action either, nothing automated checks new requests: they record mode `manual`, and a person
  decides (`docs/concepts/modes.md`). To swap one specification for another, link the new one: linking replaces.

## Read the link

`np_read {entity: "approval/action", id: 2001}`. From the result, take `id`, `entity`, `action`,
`checklist_specification_id`, `on_checklist_fail`, `time_to_reply` and `allowed_time_to_execute`.

- `checklist_specification_id` is the version the action holds, and `null` when none is linked.
- `on_checklist_fail` is `deny`, `pending` or `manual`.
- `time_to_reply` and `allowed_time_to_execute` are in milliseconds. They set when a request expires and how long an approved
  request can still be started: `docs/operations/request-lifecycle.md`.

To change `on_checklist_fail`, patch the action with the new value:
`np_patch {entity: "approval/action", id: 2001, body: {on_checklist_fail: "manual"}}`. Change it in Terraform when the action
is managed there; otherwise send the call only with the user's explicit OK.

## Which actions use a version

`np_read {entity: "approval/checklist/specification", id: "<version>"}` lists them in `associated_actions[]` (`id`, `nrn`, `entity`, `action`, `dimensions`,
`status`). The list is a preview and may be shorter than `associated_actions_count`, the full count: when it is, unlink one
action at a time with the user and read again. It covers that version only: an action linked to another version of the same
name does not appear. List the versions of the name with
`np_list {entity: "approval/checklist/specification", filters: {nrn, "name:contains": "<name>"}}` and read each; every list row
carries its own `associated_actions_count`.
