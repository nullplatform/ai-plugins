# Inbox rules

An inbox rule says what triggers a notification, who receives it and what it says. nullplatform ships
**built-in** rules (approvals, action items, deployments, builds, scopes, service actions, expiring API keys);
an organization adds its own (**custom** rules). Each rule is also a row in every person's Inbox settings, under
the rule's `category`. The API path keeps the old wire names: a rule row is `{ id, organization_id, publisher,
status, document, created_at, updated_at }`, and the definition you write is the `document`.

Writes below (`np_create`, `np_update`, `np_delete`) go through only if this connection's token allows them;
confirm with the user first (SKILL.md rule 3), except `validate` and `dry_run`, which write nothing.

## List and read

- `np_list {entity: "communications/inbox_rule"}`
- `np_read {entity: "communications/inbox_rule", id: "<id>"}`

The list answers `{ results: [...] }` with every built-in rule and the organization's own (no pagination). How to
read a row:

| Field | Meaning |
|-------|---------|
| `organization_id: null` | Built-in rule. Read-only for everyone (`403` on PUT/DELETE). Reading by id answers your organization's edit instead when there is one. |
| `organization_state.enabled` | Built-in only: `false` means the organization deactivated it, so nobody receives it. |
| `organization_state.linked` | Built-in only: the built-in rules that turn on and off together with this one. |
| `organization_state.customized` | Built-in only: the organization edited it. The edit is a second row with the same `id` and your `organization_id`; it runs instead of the built-in one. |
| `organization_state.replaced_by` | Built-in only (legacy): a custom rule `replaces` it and holds it off. |
| `status` | `active` or `deprecated` (deactivated). Only active rules fire. |
| `document.source` | What triggers it: `{ kind: invoked }` (your emission), a source name like `"deployment"` (status changes), or `{ kind: stale, ... }` (an entity stuck in a status). |
| `document.visible_to` | The one NRN the rule applies under. Absent means the organization root. |
| `document.category` | How it shows in Inbox settings: `label`, `group`, `default_mode` (`off`, `involved`, `all`), `configurable`, `allows_all`. |
| `document.audience[]` | One entry per reading (`as`): `who` (recipients), `content` (title/body templates), optional `fallback`. |

Summarize as a table: id, built-in/custom (and Edited), trigger, scope, default mode, state. When explaining one
rule, say in plain words when it fires (source + `when.conditions`), who each reading reaches, and what the
default mode means for people who never touched their settings.

## Write a rule

### Phase 1 — Discovery

Read what the definition can say before asking anything:

- `np_list {entity: "communications/inbox_rule/schema"}`
- `np_list {entity: "communications/inbox_rule/source"}`

- The schema answers `{ schema }`: the JSON Schema of a definition as an organization writes it, every property
  documented. It is the source of truth for field names and limits; read the parts you need from it rather
  than relying on memory.
- The sources answer `{ results: [{ entity, kind, statuses, delivered_statuses, fields: [{ name, type }] }] }`. A
  rule riding an entity may only name statuses in `delivered_statuses` and read the `fields` listed.

Then ask the user (one batch, recommended option first):

1. **Trigger**: an event from your own systems (invoked, Recommended for CI/workflows) / a nullplatform entity
   changing status (pick the source) / an entity stuck in a status (stale).
2. **Who receives it**: a user id sent in the data (`who.user`) / everyone who holds an action on the resource
   (`who.can`, e.g. `approval_request:approve`) / only people who chose Everything (no `who`).
3. **Default for people**: Involving me (`involved`, Recommended) / Everything (`all`) / Off (`off`).
4. **Scope**: the whole organization (Recommended) / one account, namespace or application (`visible_to`).

Ask in a second batch for the id, the label and one-line description, the severity, and (invoked) the data each
send will carry.

### Phase 2 — Draft the definition

Build the definition as JSON in the conversation (the agent has no files: the user saves it if they want a copy).
Rules the service enforces on a custom rule:

- **`id`**: lowercase letters and underscores with exactly one dot, no digits (`acme.security_finding`;
  `acme.cve2026` is refused), at most 120 characters. It is also the category id in Inbox settings and cannot
  change. Not `platform.*`. Using a built-in rule's id **edits that
  built-in rule** for the organization instead of creating a new one (see "Built-in rules" below).
- **`source`**: `{ "kind": "invoked" }`, a source name from the sources list, or
  `{ "kind": "stale", "entity", "when_status", "after" (>= 15m), "within" (<= 168h) }`.
- **`context_schema`** (invoked): JSON Schema of the data sent with each emission. It **must require `id`**
  (emissions are idempotent by it). Allowed keywords only: `type`, `properties`, `required`, `enum`, `minLength`,
  `maxLength`, `minimum`, `maximum`, `items`, `writeOnly`, `description`, boolean `additionalProperties`. No
  `pattern`, `format`, `$ref`, `$id`, `if/then/else`.
- **`category`**: all six required — `group`, `label`, `description` (one line, at most 70 characters),
  `configurable`, `allows_all` (requires `configurable`), `default_mode` (`off`, `involved`, `all`).
  `default_mode` adds nobody: `all` does not make anyone a follower. Optional
  `channels: { email: { default_mode } }` sets what people already in the audience get **by email** when they
  never changed it (email is `off` unless the rule says otherwise).
- **`severity`**: `informational`, `maintenance`, `degraded` or `outage`.
- **`audience[]`**: at least one reading. `as` names it; `action` must equal the rule id or start with it
  (`acme.security_finding.unowned`); `content.title` (and optional `body`) are templates reading
  `${{ context.<field> }}`. Titles take inline Markdown (`**bold**`, `*italic*`, `` `code` ``); bodies also take
  links and lists. Optional `content.email` / `content.slack` override the copy per medium.
- **`who`**: `{ "user": "${{ context.owner_id }}" }` (or a list, first that renders wins), or
  `{ "can": "<action>" }`. No `who`: only followers (people with Everything on the resource or above).
  `fallback` (same fields) reaches someone else when `who` resolves nobody. `exclude_actor: true` skips whoever
  caused the event.
- **`visible_to`** (optional): exactly one NRN, like `["organization=1:account=2"]`. Emissions of the saved rule
  for resources outside it answer `404`; a draft emission answers `400` on `/nrn`.
- **`keys.dedupe` / `keys.group`** (optional): must start with `<id>:`. `keys.group` defaults to
  `<id>:<context.id>` and is the thread that a source's lifecycle closes.
- **`behaviors`** (optional): an array of single-key objects, one behavior per entry:
  `[{ "delay": { "for": "5m" } }]`, `[{ "batch": { "window", "key_by", "merge" } }]` (`key_by` must include
  `organization` and `recipient`), `only_if_announced`. Never two keys in one entry. A rule with `delay` or `batch`
  answers emissions with `202`.

Minimal invoked rule:

```json
{
  "id": "acme.security_finding",
  "source": { "kind": "invoked" },
  "context_schema": {
    "type": "object",
    "required": ["id", "service", "owner_id"],
    "properties": {
      "id": { "type": "string", "description": "The scanner finding ID" },
      "service": { "type": "string" },
      "summary": { "type": "string" },
      "owner_id": { "type": "integer", "description": "The nullplatform user who owns the service" }
    }
  },
  "category": {
    "group": "security",
    "label": "Security findings",
    "description": "Vulnerabilities your CI scanners report.",
    "configurable": true,
    "allows_all": true,
    "default_mode": "involved"
  },
  "severity": "degraded",
  "audience": [
    {
      "as": "owner",
      "who": { "user": "${{ context.owner_id }}" },
      "action": "acme.security_finding",
      "content": { "title": "Security finding on ${{ context.service }}", "body": "${{ context.summary }}" }
    }
  ]
}
```

Never send `publisher` or `organization_id`: the service sets them and refuses a body that carries them.

### Phase 3 — Validate (no write, read permission is enough)

`np_create {entity: "communications/inbox_rule/validate", body: {definition: <draft>, mode: "new"}}`, or
`{definition, mode: "edit", type_id: "<id>"}` for an existing rule. Always `200 { valid, problems: [{ path, message }] }`,
for a good or a bad document alike. It runs every check of a save, including the caps and "already exists". Fix
each `path` and repeat until `valid: true`.

### Phase 4 — Dry-run and send a test to yourself (invoked rules)

The upstream does this with a **draft emission**: an emission that carries the rule's `definition` in its body
(next to `nrn`, `context` and the optional `deliver_to`), run as a dry run or with `"deliver_to": "me"`, so
nothing is saved. **This server cannot reach it** (the catalog only has
`communications/inbox_rule/emission`, for a saved rule): `needs CLI: draft emission of an unsaved rule` — no
tool does it yet, the user tests the draft in the dashboard rule editor. Tell the
user, and offer these options:

- Have the user test the draft in the dashboard's rule editor (Platform Settings > Communications), then continue
  at Phase 5.
- Or save first (Phase 5), then run the same checks on the saved rule (emission.md: `filters: {dry_run: "true"}`,
  then `"deliver_to": "me"`). An invoked rule notifies nobody until something emits it, so saving first reaches no
  one; confirm that with the user and be ready to deactivate it if the test fails.

What the draft route answers, to know what the user will see in the editor (same shapes as the saved rule's
dry run): `{ would_emit: [{ as, recipients, payload, existing? }], rejected, deferred?, unreached?: [{ as, reason }] }`.
`recipients` and `rejected` are counts; `unreached[].reason` is `nobody` (`who` resolved nobody), `no_watchers`
(a followers-only reading with no followers) or `preferences` (everyone it reached turned it off). A send test
answers `201 { emitted: [...], rejected: 0, test: true }` (it reached you) or `200` with `emitted: []` (the
rule's conditions rejected the context). Ask the user to open their bell and check the wording.

Rules that ride a nullplatform entity (`source` is a name, or stale) cannot be emitted at all; validate them and
save with `dry_run` first.

### Phase 5 — Save (confirm first)

Show the final definition and ask for an explicit yes, then:

- Dry run of the save itself (`200 { valid: true }`, nothing written):
  `np_create {entity: "communications/inbox_rule", filters: {dry_run: "true"}, body: <definition>}`
- Create (`201` with the stored row): `np_create {entity: "communications/inbox_rule", body: <definition>}`

Update an existing custom rule with a full replacement (the body's `id` must equal the path's). This is
`np_update`, not `np_patch`, because the only update the API has is a PUT that replaces the whole document and
clears whatever the body leaves out (so start from the rule's current `document`):

- `np_update {entity: "communications/inbox_rule", id: "<id>", filters: {dry_run: "true"}, body: <definition>}`
- `np_update {entity: "communications/inbox_rule", id: "<id>", body: <definition>}`

A rule scoped below the organization root must restate its `visible_to` on the update; leaving it out reads as a
move to the root. Moving a rule needs `type:write` over both NRNs. Editing a rule never changes notifications
already sent.

### Phase 6 — Verify

Read it back (`np_read {entity: "communications/inbox_rule", id}`) and confirm `status: active`. For an invoked
rule, run one dry-run emission against the saved rule with a real `nrn`. Then hand over to emission.md to wire it
into the user's pipeline.

## Deactivate, reactivate, delete

All change real state: confirm first.

| Goal | Call |
|------|------|
| Deactivate a custom rule (frees its slot, sent notifications stay) | `np_delete {entity: "communications/inbox_rule", id}` |
| Reactivate it | `np_update {entity: "communications/inbox_rule", id, body}` with the full definition and `"status": "active"` at its top level, next to `id` (takes a slot again; PUT replaces the whole rule) |
| Delete it for good, with everyone's Inbox settings for it | `np_delete {entity: "communications/inbox_rule/permanent", id}` (only once deactivated, else `409` with `detail` "Deactivate the type before deleting it") |

Prefer deactivating. Confirm before `permanent`: it cannot be undone and it removes people's settings.

## Built-in rules

| Goal | Call |
|------|------|
| Turn a built-in rule off (or back on) for the organization | `np_update {entity: "communications/inbox_rule/organization_state", id, body: {enabled: false}}` / `{enabled: true}` (the body is the whole state, so PUT is right) |
| Edit a built-in rule for the organization | `np_create {entity: "communications/inbox_rule", body}` with a document whose `id` is the built-in id (start from the `document` of `np_read {entity: "communications/inbox_rule", id}`). Only built-ins that ride an entity can be edited; invoked and stale ones (`api_key.expiring`) cannot. |
| Change an existing edit | `np_update {entity: "communications/inbox_rule", id, body}`: it updates your organization's row, never the built-in |
| Discard the edit (Reset to default) | `np_delete {entity: "communications/inbox_rule/customization", id}` |
| Start a new rule from a built-in one | Copy its `document`, give it a new id under your own prefix, and create it |

`organization_state` answers for the rule and the built-in rules linked to it, which turn on and off together.
An edited built-in rule stays at the organization root (`visible_to` exactly `organization=<id>`), is always
active and keeps the built-in id and source. Deactivating it (`np_delete` on the rule) answers `409`
(`CUSTOMIZED_DEFAULT`): reset it with `customization`, or turn it off with `organization_state`.

## Limits

- Up to **50 active custom rules** per organization, edited built-in rules included.
- Up to **10 active rules watching the same entity** (for example deployments).
- Both are reported by `validate` and by `dry_run` as located problems.

## CLI equivalents (for the user to run, when their CLI has `np communications`)

```
np communications inbox rule list
np communications inbox rule read --id <id>
np communications inbox rule schema
np communications inbox rule validate --body validate.json
np communications inbox rule create --body inbox-rule.json
np communications inbox rule update --id <id> --body inbox-rule.json
np communications inbox rule delete --id <id>          # deactivates
```

Known limits: `dry_run` is not sent by the CLI (use `validate`, or `"deliver_to": "me"` on an emission);
`inbox rule list` accepts `--offset/--limit/--all` but the service ignores them and answers every rule.
`organization_state`, `/customization` and `/permanent` have no CLI command: use the API.
