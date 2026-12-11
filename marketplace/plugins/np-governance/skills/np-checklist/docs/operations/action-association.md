# Linking a specification to an action

An approval action decides its requests with a checklist or with policies, never both. The link is the action's
`checklist_specification_id`: the version of a specification the action evaluates. A request evaluates the version the action
holds when the request starts.

## Pick the path first

Before creating or changing an association that your organization manages with Terraform, read
`${CLAUDE_PLUGIN_ROOT}/skills/np-rules/rules/iac-rule.md`.

| Your organization | Path |
|---|---|
| Manages approvals with Terraform | The `nullplatform_approval_action_checklist_specification_association` resource. |
| Does not, or this is a sandbox | The scripts below. |
| Has an action that still runs on policies | Not an operation of this skill: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`, "One action, one mode", says what to do. |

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

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/set_action_specification.sh \
  --action-id 2001 \
  --specification-id spec_0000000000000001
```

The wire call is `POST /approval/action/2001/checklist_specification` with `{"checklist_specification_id": "..."}`. It answers
`200`:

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
   overwrites a value that is set. `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` says what each value does.

Runs already started are unaffected: they evaluate the snapshot they took. The next request uses the new version, so a clean
cutover is a link made ahead of time.

After linking, dry-run it (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`, "Dry-run").

### Errors

Match an error on its status and title (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/troubleshooting.md` says how a body reads).

| Status | Title | Cause | Fix |
|---|---|---|---|
| `409` | "Approval action already has policies; cannot also assign a checklist specification" | The action still has policies. `detail` says how many. | Terraform guide or the nullplatform team, per the table above. |
| `404` | "Checklist specification not found" | The specification does not exist, or is deleted. | Read it with `get_specification.sh`; create a new one. |
| `400` | "The checklist specification ID is not valid" | `checklist_specification_id` is missing or not a string. | Send the id of a version. |

The reverse also holds: attaching a policy to an action that holds a checklist answers `409`.

## Unlink

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/remove_action_specification.sh --action-id 2001
```

- It answers `204` and prints nothing, whether or not a specification was linked.
- Runs already started keep their snapshot.
- With no policies on the action either, nothing automated checks new requests: they record mode `manual`, and a person
  decides (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`). To swap one specification for another, link the new one: linking replaces.

## Read the link

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/fetch_np_api_url.sh "/approval/action/2001" \
  | jq '{id, entity, action, checklist_specification_id, on_checklist_fail, time_to_reply, allowed_time_to_execute}'
```

- `checklist_specification_id` is the version the action holds, and `null` when none is linked.
- `on_checklist_fail` is `deny`, `pending` or `manual`.
- `time_to_reply` and `allowed_time_to_execute` are in milliseconds. They set when a request expires and how long an approved
  request can still be started: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`.

To change `on_checklist_fail`, `PATCH /approval/action/{id}` takes `{"on_checklist_fail": "manual"}`. The skill's scripts and
np-api do not send that call. Change it in Terraform when the action is managed there; otherwise do it with the user's explicit
OK through a tool that can.

## Which actions use a version

`get_specification.sh --id <version>` lists them in `associated_actions[]` (`id`, `nrn`, `entity`, `action`, `dimensions`,
`status`). The list is a preview and may be shorter than `associated_actions_count`, the full count: when it is, unlink one
action at a time with the user and read again. It covers that version only: an action linked to another version of the same
name does not appear. List the versions of the name with `list_specifications.sh --name` and read each; every list row
carries its own `associated_actions_count`.
