---
name: np-communications
description: "Operate nullplatform Communications (formerly the Notification Center) through the nullplatform MCP tools. Use when the user mentions the dashboard bell or inbox, inbox rules or custom notification types (write, validate, test, turn off, reset a built-in), emitting a notification to people from CI or a workflow, announcements and banners (publish, schedule, close), inbox settings or notification preferences, Slack delivery destinations or email notifications, or why someone did or did not get a notification. Does NOT cover agent notification channels, which route platform events to agents, webhooks or CI runners (use np-notification-manager)."
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "draft emission (POST /communications/inbox_rule/emission, dry run or send test of an unsaved rule): not reachable"
    - "POST /communications/render (preview of the bell, email and Slack): not reachable"
    - "read inbox settings, categories, delivery capabilities (/communications/inbox_setting, /inbox, /category, /delivery/capabilities): not reachable"
    - "write inbox settings (PUT /communications/inbox_setting): not reachable; each person changes their own in the dashboard"
    - "notification deliveries, delivery destinations and their test, Slack status (/communications/notification/<id>/delivery, /delivery_destination, /delivery_destination/<id>/delivery, /delivery_destination/<id>/test, /slack/status): not reachable"
    - "the np communications CLI: the user runs it in their own terminal or pipeline"
  drop: []
---

# np-communications

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Communications is how nullplatform reaches people inside the product: each person's **inbox** (the bell),
**announcements** from the organization's admins (in the bell, as a banner, or both), and **inbox rules**
that decide what triggers a notification, who receives it and what it says. This skill is for a customer's
platform team operating it through the public API.

## Critical Rules

1. **Scope check first, by direction.** Platform events delivered *to* agents, webhooks or CI runners (agent
   notification channels, the entities `notification/channel` and `notification`) are a different service: say so and hand off
   to `np-notification-manager` (`np_skill_read {name: "np-notification-manager"}`). Anything that reaches
   *people* (the bell, inbox, announcements, banners, inbox rules, inbox settings, Slack or email about those
   notifications) is this skill, including a CI job that notifies people's inboxes.
2. **Every call goes through the MCP tools**, with the entities `communications/inbox_rule`,
   `communications/inbox_rule/{schema,source,validate,emission,organization_state,customization,permanent}`,
   `communications/notification`, `communications/notification/{manage,close}`. `np_describe {entity}` gives a
   body schema when one is needed. Writes (`np_create`, `np_update`, `np_patch`, `np_delete`) go through only if
   this connection's token allows them. The `np communications ...` CLI is for the user to run in their terminal
   or pipeline; this session cannot run it. Not every released CLI has it: if `np communications --help` fails on
   the user's machine, give them the payload and the call instead.
3. **Confirm before any write that changes something.** Show the full body (the inbox rule definition, the
   emission, the announcement) and the exact call, then wait for an explicit yes. A published announcement and
   an emitted notification cannot be taken back from the people they already reached. Checks that write nothing
   need no confirmation: `communications/inbox_rule/validate`, any `filters: {dry_run: "true"}`. A send test
   (`"deliver_to": "me"`) reaches only the caller's own bell: say so before running it, no confirmation needed.
4. **Test before activating.** An invoked rule goes validate → dry-run → `"deliver_to": "me"` → save (the dry run
   and send test of an *unsaved* draft need the draft emission route, which this server cannot reach: see
   inbox-rules.md Phase 4). A rule that rides a nullplatform entity (a source name, or stale) cannot be emitted:
   it goes validate → save with `dry_run` → save. Never skip straight to saving, and never emit for real to try
   a rule out.
5. **Idempotency is by `context.id`, one id per resource.** Retrying the same `id` for the same `nrn` is safe
   (`200`, `existing: true`); the same `id` for another `nrn` is a `409`. Build the id from the event, never a
   random value per attempt.
6. **Read the body.** Tell outcomes apart by shape: `emitted[]` with `existing: true` (a retry), `{ deferred }`
   (202), `would_emit` (dry run), `test: true` (send test). Errors tell apart by shape too:
   `{ message, errors: [{ path, message }] }` is a located 400 (fix each `path`);
   `{ message, id, detail }` is a business error (403, 404, 409, 422; `detail` says what to do when it is set);
   a bare `{ message }` is a denied permission (401, see Permissions); `{ statusCode, error }` comes from the
   public API gateway (a root token, see troubleshooting.md).
7. **Use the product's words** with the user: Communications, Inbox rules, Announcements, Inbox settings,
   Delivery destinations. The wire keeps older names (`kind: broadcast`, `type_id`, `organization_state`) and the
   permissions are still `notification_center:*`.
8. **Wizards are plain questions** to the user, a short batch of at most 4, recommended option first.

## Commands

| Command | What it does | Reference |
|---------|--------------|-----------|
| `rules` | List inbox rules (built-in and custom) with state and scope | docs/inbox-rules.md |
| `rule <id>` | Read one inbox rule and explain when it fires and who it reaches | docs/inbox-rules.md |
| `new-rule` | Guided: write an inbox rule from the schema, validate, save | docs/inbox-rules.md |
| `emit <id>` | Wire an invoked rule into a workflow or CI step, with retries | docs/emission.md |
| `announce` | Guided: publish, schedule or update an announcement or banner | docs/announcements.md |
| `close <group_key>` | Close every open announcement of a thread | docs/announcements.md |
| `why <who> <what>` | Diagnose why someone did or did not get a notification | docs/troubleshooting.md |

Read a reference with `np_skill_read {name: "np-communications", path: "docs/<file>.md"}`.

## Inbox rules (docs/inbox-rules.md)

List and read (`np_list` / `np_read` on `communications/inbox_rule`), write from
`np_list {entity: "communications/inbox_rule/schema"}` and the sources from
`np_list {entity: "communications/inbox_rule/source"}`, validate, save, deactivate, delete, edit or reset a
built-in rule, turn a built-in rule off for the organization. Dry run and send test of an unsaved draft: gap.

## Emitting from a workflow or CI (docs/emission.md)

`np_create {entity: "communications/inbox_rule/emission", id: "<rule id>", body: {nrn, context}}`: idempotency,
status codes, credentials, the CLI form and a retry-safe pipeline step (content for the user to wire).

## Announcements (docs/announcements.md)

Broadcasts to the organization in the bell (`inbox` surface), as a banner (`banner` surface), or both;
`publish_at` / `expires_at`; editing, closing by `group_key`, deleting.

## Troubleshooting (docs/troubleshooting.md)

"Why didn't X get this notification?" and "why did Y get it?": the order to check things in, what the API can
and cannot show you (inbox settings, deliveries and destinations are not readable from here), and the error table.

## Permissions

The caller's role must grant these actions (names keep the old prefix). A missing one answers **`401`** with
`{ "message": "You're not authorized to perform this operation." }`: the body never names the action, so match
the call against this table to find it. The same `401` also answers a token that failed verification; an
expired one says `"The token has expired"` instead. Use `np_auth_status` to see the session.

| Operation | Action | Over |
|-----------|--------|------|
| List / read inbox rules, schema, sources, validate | `notification_center:type:read` | organization |
| Create / update / deactivate / delete an inbox rule | `notification_center:type:write` | the rule's scope (`visible_to`) |
| Emit an invoked inbox rule (also its dry run and send test) | `notification_center:notification:create` | the emission's `nrn` |
| Create an announcement | `notification_center:notification:create` | the organization |
| List / read announcements and notifications | `notification_center:notification:read` | organization |
| Edit or close announcements (`np_patch`, `.../close`) | `notification_center:notification:write` | organization |
| Delete an announcement | `notification_center:notification:delete` | organization |

Also in the platform, not reachable from this server: a notification's deliveries (`notification:read` over its
`nrn`), delivery destinations (`type:read` / `type:write` over the destination's `nrn`), categories, channel
capabilities, the render preview and the caller's own inbox and settings (`inbox:read` / `inbox:write`).

This skill never writes inbox settings: each person changes their own in the dashboard.

In the dashboard, Communications under Platform Settings is shown to Admin and Ops, and announcements to Admin
only. A CI key needs only `notification_center:notification:create` to emit.

## Docs

- Product docs: `https://docs.nullplatform.com/docs/communications`, `.../communications/inbox-rules`,
  `.../communications/announcements`; `np_docs_search {query, section: "notifications"}`.
