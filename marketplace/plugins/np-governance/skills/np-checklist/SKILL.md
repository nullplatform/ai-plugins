---
name: np-checklist
description: Author, link, test and read Nullplatform approval checklists, and answer their manual items. Use when the user asks to create, validate, update or delete a checklist specification (formerly "checklist template"), link one to an approval action, dry-run it, read a checklist run (items, events, logs), approve, reject or withdraw a manual item or apply an override, ask for manual review, or find out why an approval request waits, failed or did not start its action.
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/*.sh), Bash(${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/fetch_np_api_url.sh *)
---

# np-checklist

A checklist is a way for an approval action to decide its requests: a **specification** lists items (`condition`, `manual`,
`external`, `group`), each a `gate`, `informational` or `override`. A request that meets an action with a linked
specification gets a **run**: it evaluates the items and derives an outcome. This skill authors specifications, links them,
tests them, reads runs and answers manual items. Checklists are in early release and may not be enabled for every
organization; a user who wants them on reaches out to the nullplatform team.

Scripts live in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/` and call the API through the `np-api` skill, which
holds the authentication (`${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/check_auth.sh` verifies it).

## Critical Rules

Each rule is the short form of a fact that one file owns. Read the owner before you act on the rule.

1. **Never `curl` `api.nullplatform.com`.** The scripts delegate to `${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/fetch_np_api_url.sh`; for a route with no script, use it too.
2. **Infrastructure changes only via IaC.** The specification and its link to an action are modeled in the Terraform provider (`nullplatform_checklist_specification`, `nullplatform_approval_action_checklist_specification_association`). Before creating or changing a specification or an association that your organization manages with Terraform, read `${CLAUDE_PLUGIN_ROOT}/skills/np-rules/rules/iac-rule.md`. The write scripts are for organizations that do not use Terraform, for a sandbox, and for an exception the user authorizes.
3. **Ids are opaque and never ordered.** "Latest" comes from `created_at` or `version`; use ids as returned and never send one on create. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md`.
4. **One action, one mode.** An action runs on a checklist or on policies, never both: linking to an action with policies is `409`. Moving an action to a checklist is not an operation of this skill: for Terraform, follow the provider's guide (`https://registry.terraform.io/providers/nullplatform/nullplatform/latest/docs/guides/migrate-approval-policies-to-checklist`); otherwise, reach out to the nullplatform team. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.
5. **A run keeps the specification and context it started with.** Read the run's `specification_snapshot`, never the live specification, to know what was evaluated. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md`.
6. **A version is immutable.** Every update mints a new id and the action keeps the old one until you link the new one. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md`.
7. **Validate before every create and before every update that sends a definition, and read `warnings[]` after every save.** A mistyped key saves and does nothing. The scripts validate first. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`.
8. **Every item has `type`, `behavior` and a `title`**; `severity` is `critical`, `major`, `minor` or `info`; the ids `and`, `or`, `not`, `true` and `false` are reserved; an `external` item needs `external.kind`. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`.
9. **Condition paths carry no `context.` prefix**: `build.metadata.coverage.lines.percent`. Only `{{ context.* }}` placeholders in `external.inputs` keep it. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`.
10. **An override matters once one gate fails.** Declare it at the top level: an `any` group rejects it and an `all` group makes it an OR term. A custom `aggregation.expression` ignores overrides. Owners: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`, `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/aggregation.md`.
11. **Anyone who can read the approval request can answer a manual item; its validations narrow who.** Rules that read the actor gate approve, reject and withdraw. Four-eyes is `actor.user_id` `$ne` `"$approval.requested_by"`, with no `.id`. `actor.can_approve` keeps an item for approvers. `require_comment` applies to approve and reject. Owners: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`, `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/permissions.md`.
12. **Ask "can I answer?" of the run read with the reader's own token**: `items[].actionable_by_me`. The list's `checklist.items_summary.first_pending_actionable_by_me` is computed for the requester, not the reader. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`.
13. **Read item states in `items[]` of the run read** (`items[].status`, `items[].state`). Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md`.
14. **On a deployment group, an item that reads the deployment runs once per deployment.** Sign each child by its own id from `items[].id`; a `PATCH` on the group's id is `400`. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md`, "One item per deployment".
15. **A deployment group gated by different checklist actions has one composite run**: no single specification, item ids prefixed `s<n>__`. Mixing checklist and policy actions in one group is not supported. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`.
16. **An external validation dispatches the notification action `checklist:item:validation_dispatched`** and a workflow closes it with the plugin `np-checklist-validation-resolve`. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md`, "External validations".
17. **`on_checklist_fail` on the action (`deny`, `pending`, `manual`; unset reads `pending`) decides what a failed run does to the request.** `pending` notifies nobody until someone asks for manual review. The skill has no script to set it: it is the `on_checklist_fail` argument of `nullplatform_approval_action` in Terraform, or the user's change to the action. Owners: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` (choosing), `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md` (operating).
18. **Approval does not have to start the action.** `definition.execution_trigger` decides; read `execution.on_approval` on the run read. `POST /approval/{id}/execute` has no script here. Owners: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md`, `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`.
19. **Ask the user first** before any write outside the sandbox, and before each of these: `ask_for_manual.sh` (it notifies reviewers and cannot be undone), a cancel and an execute (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`), `set_action_specification.sh` and `remove_action_specification.sh` (a link changes the live gate for every new request: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/action-association.md`), a delete (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`), and an answer to a manual item on their behalf (`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`).
20. **Match errors on the `status` and the `title`**, never on a `code`: a business error body has none (it has `type`, `status`, `title`, `detail`, `message`, often an `id`, and, on a `422`, `errors[]`). A missing permission's `403` carries the generic `code: "forbidden"` and the title "Insufficient permission"; a `403` with another title is a business refusal, not a role question. Scripts exit `1` on any API error. Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/troubleshooting.md`.
21. **Names and titles are sentence case with spaces** (ids keep their machine shape). Owner: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md`, "Titles and names".
22. **NRNs are `<type>=<id>` pairs joined by single colons**: `organization=1:account=2:namespace=3`. The API refuses a double colon with `400` "Illegal NRN string" before validating anything.

## Routes the skill uses

All under `https://api.nullplatform.com`. The skill calls these and no others.

| Route | Used by |
|---|---|
| `GET` / `POST /approval/checklist/specification` | `list_specifications.sh`, `create_specification.sh` |
| `GET` / `PATCH` / `DELETE /approval/checklist/specification/{id}` | `get_specification.sh`, `update_specification.sh`, `delete_specification.sh` |
| `POST /approval/checklist/specification/validate` | `validate_specification.sh` |
| `POST` / `DELETE /approval/action/{id}/checklist_specification` | `set_action_specification.sh`, `remove_action_specification.sh` |
| `GET /approval/action/{id}` | no script; `np-api` |
| `PATCH /approval/action/{id}` (`on_checklist_fail`) | no script; `np-api` does not allow it, so it is the user's call |
| `POST /approval/dry-run` | `dry_run_specification.sh` |
| `GET /approval`, `GET /approval/{id}` | `list_runs.sh`; `GET /approval/{id}` through `np-api` |
| `GET /approval/{id}/checklist` | `get_run.sh` |
| `GET /approval/{id}/checklist/events` | `list_events.sh` |
| `GET /approval/{id}/checklist/items/{itemId}/logs` | `list_item_logs.sh` |
| `PATCH /approval/{id}/checklist/items/{itemId}` | `manual_approve_item.sh` |
| `POST /approval/{id}/checklist/ask-for-manual` | `ask_for_manual.sh` |
| `POST /approval/{id}/checklist/items/{itemId}/retry` | no script |
| `POST /approval/{id}/checklist/items/{itemId}/validations/{validationId}` (validation callback) | a workflow, not a script |
| `GET /approval/{id}/can_execute` | no script; `np-api` |
| `POST /approval/{id}/cancel` | no script; `np-api` with `--data '{}'` |
| `POST /approval/{id}/approve`, `/deny`, `/execute` | no script; the user's call |

## Scripts

Every script takes the flags below and prints the response body on stdout. Exit `0` is success. Exit `1` is a usage error, an
API error (a JSON body with a numeric `status` of 400 or more and a `title`), `valid: false` from `validate`, a failure of
`np-api`, or a response that is not JSON. On an API error stderr has `Error <status>: <title>`, then `detail`, then one
`<rule or code>: <message>` line per `errors[]` entry; stdout keeps the raw body. Warnings go to stderr as
`Warning <rule>: <message>` and never change the exit code. A `204` prints nothing.

| Script | Flags |
|---|---|
| `list_specifications.sh` | `--nrn` `[--status]` `[--name]` `[--limit]` |
| `get_specification.sh` | `--id` |
| `validate_specification.sh` | `--nrn` `--name` `--definition-file` `[--description]` |
| `create_specification.sh` | `--nrn` `--name` `--definition-file` `[--description]` |
| `update_specification.sh` | `--id` `[--definition-file]` `[--name]` `[--description]` |
| `delete_specification.sh` | `--id` |
| `set_action_specification.sh` | `--action-id` `--specification-id` |
| `remove_action_specification.sh` | `--action-id` |
| `dry_run_specification.sh` | `--nrn` `--action` `--context-file` `[--dimensions]` `[--entity]` `[--entity-id]` `[--approval-mode]` |
| `list_runs.sh` | `--nrn` `[--status]` `[--limit]` |
| `get_run.sh` | `--approval-id` |
| `list_events.sh` | `--approval-id` `[--types]` `[--limit]` `[--after-sequence]` |
| `list_item_logs.sh` | `--approval-id` `--item-id` `[--level]` `[--limit]` |
| `manual_approve_item.sh` | `--approval-id` `--item-id` `--decision approve\|reject\|withdraw` `[--message]` `[--inputs]` `[--reason]` |
| `ask_for_manual.sh` | `--approval-id` `[--reason]` |

`--definition-file` and `--context-file` take YAML or JSON. What a script does and what its flags mean is in its header and in the doc
below that owns the operation.

## What to read before what

Read the file when its condition holds, before you act.

| Before you | Read |
|---|---|
| Explain what a specification, version, run or event is, or which entity a field belongs to | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/model.md` |
| Decide between policies and a checklist, handle a deployment group or composite run, or choose `on_checklist_fail` or `execution_trigger` | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/modes.md` |
| Write or change a definition: item types, `behavior`, override, `applies_when`, per-deployment items, visibility, `output` and `x-display` | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/item-types.md` |
| Choose between derived aggregation and a custom `expression`, or explain an `outcome_reason` | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/aggregation.md` |
| Give a manual item `inputs` or `validations`, restrict who may answer, or use an external validation | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/inputs-and-validations.md` |
| Tell a person which role they need, or meet a `403` | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/concepts/permissions.md` |
| Create, update, validate, dry-run or delete a specification, or name items | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/specifications-crud.md` |
| Link or unlink a specification, or find which actions use a version | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/action-association.md` |
| Read a run, its events or an item's logs, or explain a field of the run read | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/runs-inspection.md` |
| Approve, reject, withdraw or override an item, or check whether someone can | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md` |
| Say what a request waits on, ask for manual review, start, cancel or deny, or explain `expired` | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md` |
| Diagnose an error or a request that is stuck | `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/troubleshooting.md` |

## Examples

### 1. Author, validate and create a specification

```bash
cat > ./prod-deploy-gate.yaml <<'EOF'
items:
  - id: coverage_gate
    type: condition
    behavior: gate
    severity: major
    title: Coverage above 80%
    query:
      "build.metadata.coverage.lines.percent": { "$gt": 80 }

  - id: security_signoff
    type: manual
    behavior: gate
    title: Security team sign-off
    description: Required for releases that touch authentication or personal data.
    require_comment: true

  - id: cab_override
    type: manual
    behavior: override
    title: CAB emergency override
    description: Use only when a blocking gate is misconfigured and a release must ship now.
    validations:
      - id: four_eyes
        message: Someone other than the requester must confirm.
        rule:
          "actor.user_id": { "$ne": "$approval.requested_by" }

  - id: snyk_report
    type: external
    behavior: informational
    title: Snyk report
    external:
      kind: snyk-report
      trigger: auto
      inputs:
        release_id: "{{ context.release.id }}"
EOF

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/validate_specification.sh \
  --nrn "organization=1:account=2:namespace=3" \
  --name "Production deploy gate" \
  --definition-file ./prod-deploy-gate.yaml

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/create_specification.sh \
  --nrn "organization=1:account=2:namespace=3" \
  --name "Production deploy gate" \
  --definition-file ./prod-deploy-gate.yaml \
  --description "Coverage, security sign-off and a CAB override."
```

The create answers with the new `id` (`spec_…`; specifications created before the rename keep `tmpl_…` ids, and both are opaque) and prints any `warnings[]` on stderr. Fix every warning before you link.

### 2. Link it, then dry-run

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/set_action_specification.sh --action-id 2001 --specification-id spec_0000000000000001

cat > ./sample-context.json <<'EOF'
{ "build": { "metadata": { "coverage": { "lines": { "percent": 76 } } } }, "release": { "id": "rel_1" } }
EOF

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/dry_run_specification.sh \
  --nrn "organization=1:account=2:namespace=3" \
  --action deployment:create \
  --context-file ./sample-context.json
```

A dry run has no specification id: the API matches the action by NRN, action and dimensions, and the entity when one is sent (`--dimensions '{"environment":"production"}'`
when the action is defined for them) and reads the specification through its link. The script sends `checklist` mode unless
you pass another, so an action with no linked specification answers `400` "The requested approval_mode='checklist' could not be
honoured". Only `--approval-mode auto` or `policy` answer a "no checklist" preview. Linking changes the live gate for every new
request on that action: link only to an action nothing triggers yet, or with the user's OK (rule 19). The preview returns
`preview.items[]` with each item's `predicted_status`, and `preview.aggregate_prediction`. A `409` on the link means the
action still has policies (rule 4).

### 3. Find the failed runs and read why

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/list_runs.sh --nrn "organization=1:account=2:namespace=3" --status pending --limit 20 \
  | jq '.results[] | select(.checklist.final_outcome == "fail") | {id, created_at, waiting_on: .checklist.waiting_on, outcome: .checklist.final_outcome}'

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/get_run.sh --approval-id 1001 \
  | jq '{aggregate_status, final_outcome, outcome_reason, waiting_on,
         failed_gates: [.items[] | select(.status == "failed" and .behavior == "gate")
                        | {id, title, query: .state.details.query}]}'

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/list_events.sh --approval-id 1001 --types item.status_changed,aggregation.evaluated
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/list_item_logs.sh --approval-id 1001 --item-id coverage_gate --level error
```

### 4. Answer a manual item

```bash
# Which items can this caller answer now?
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/get_run.sh --approval-id 1001 | jq '.items[] | select(.actionable_by_me) | {id, title}'

${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh --approval-id 1001 --item-id security_signoff \
  --decision approve --message "Threat model reviewed, no change to the authentication surface."

# Take an answer back while the run is open
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/manual_approve_item.sh --approval-id 1001 --item-id security_signoff \
  --decision withdraw --reason "Answered the wrong request."
```

With `--decision reject`, pass `--message` too when the item has `require_comment`. An item with `inputs` takes them as
`--inputs '{"ticket": "CHG-0042"}'` on approve. A `422` lists the failing rules in `errors[]`:
`${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/manual-approvals.md`.

### 5. A run failed and the request waits

With `on_checklist_fail: pending`, a failed run leaves the request `pending` and notifies nobody. The requester decides:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/get_run.sh --approval-id 1001 | jq '{outcome_reason, waiting_on, available_actions}'
```

- Fix the cause and redeploy: the new request evaluates the checklist again. Cancel the stuck one:
  `${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/fetch_np_api_url.sh --method POST --data '{}' "/approval/1001/cancel"`.
- Or hand it to reviewers: `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/scripts/ask_for_manual.sh --approval-id 1001 --reason "The coverage gate is a known false positive."`

Both change a real request: ask the user first. The rest of what follows a run is in `${CLAUDE_PLUGIN_ROOT}/skills/np-checklist/docs/operations/request-lifecycle.md`.

## Related skills

- `np-api`: authentication and the fetch wrapper every script uses.
- `np-lake`: analytical SQL over approval requests and runs, for reports across many requests.
- `np-investigation-diagnostic`: approval requests that are stuck, classic mode included.
- `np-developer-actions`: the deployments and scopes whose events create the approval requests a run evaluates.
- `np-rules`: the IaC rule rule 2 points to.
