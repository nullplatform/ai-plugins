---
name: np-report
description: Generate, modify, and persist nullplatform dynamic reports (dashboards) to the Reports API. Use whenever the user asks to create, update, list, publish, or delete a report/dashboard/visualization/metrics view backed by the nullplatform Customer Lake. Generates the full report definition JSON (JSON Schema + ui_schema + SQL queries) itself, validates queries best-effort against the Lake, and saves a draft via the Reports API.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "list report categories (GET /report_category is not in the public API catalog, so np_list cannot reach it)"
  drop: []
---

# np-report

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Generate nullplatform dynamic reports and persist them to the Reports API. The frontend renders
them natively with `DynamicForm`; this skill produces the definition and saves it — it does not render.

## STOP — READ FIRST

1. **You write the JSON yourself.** No widget builders, no `validate_report`, no
   temporary merge operations. Build one report definition and persist it with `np_create` /
   `np_patch` (see Step 6). There is no file to write: the definition is the `body` of the call.
   If the user wants to keep it, return the JSON in your answer.
2. **The API key is `ui_schema`** (snake_case only).
3. **Queries** are `{ source, params?, target, mapping? }`; `params.<ph> = { "scope": "#/properties/<filter>" }`;
   SQL uses `{name:Type}` placeholders and ends with `FORMAT JSON`.
4. **Every filter has a `default`.** Visualizations use `options.widget`, never `options.format`.
5. **Default save is a draft.** Publishing is a separate explicit command.
6. **Always confirm before you persist.** Never create, update, or publish a report without first
   showing the user the plan and getting an explicit "yes" (see Workflow Step 3). Anything ambiguous
   is a question, not a guess. `np_create` / `np_patch` / `np_delete` go through only if this connection's token allows them.
7. **A persisted `source` MUST be a single executable read statement** — one `SELECT` or `WITH … SELECT`
   that ends in `FORMAT JSON`. NEVER store `EXPLAIN`, a trailing `;`, SQL comments, or more than one
   statement. The Lake rejects those at render time with `DB::Exception: SQL statement is not allowed`,
   which is what the user sees in the dashboard. `EXPLAIN` is for the validation step ONLY — it is
   never written into the report.

## Language

This SKILL.md and all skill docs are written in English. The **dashboard's** language is the user's
choice: **ask** whether they want the dashboard in **English or Spanish** as part of the plan
confirmation (Step 3). Default to **English** when unspecified or unclear. Render the entire dashboard
in the single chosen language — every label, title, axis, header, chip label, empty state — never
mixed. Narrate to the user in the language they are writing to you.

## SQL rules (essentials)

- Table prefixes: `core_entities_deployment`, `core_entities_build`, `core_entities_scope`, …
- Always `FINAL` and `_deleted = 0` (except `audit_events`, `scm_code_commits`, `scm_code_repositories`).
- **`audit_events` REQUIRES a `date` filter.** It is partitioned by day (233M rows, 42.8 GiB) — without a bound the engine opens all ~870 daily partitions. A shipped report had an unfiltered CTE over it and took **312 s per widget**; the same read bounded to 7 days is 43 parts / 6.5M rows instead of 1640 / 233M. Bind it to the dashboard's own date-range filter, and never widen it past what the widget shows.
- **Never read `audit_events` to resolve a user's email — join `auth_user` instead.** `auth_user` has `id` and `email` directly (43K rows): `LEFT JOIN auth_user FINAL AS u ON toString(u.id) = toString(d.created_by) AND u._deleted = 0`. Its `email` is `Nullable(String)`, so filter with `notEmpty(coalesce(u.email, ''))`. Building a `user_id → email` map out of `audit_events` is what cost that report its 312 s; `auth_user` returned **identical rows in 0.2 s**. It also carries `user_type`, which is how you exclude `machine` accounts (API keys) from anything ranking people.
- Deployment success = `status = 'finalized'`; build success = `status = 'successful'`.
- Environment lives in `core_entities_scope_dimension` (`dimension_slug = 'environment'`, column `value_slug`).
- Time: `now() - INTERVAL N DAY` (or HOUR).
- **Default a time-period filter to a date-range picker (From/To)** — `format: "date-range"` with the `parseDateTimeBestEffortOrNull` + `coalesce` SQL pattern (see `docs/filters-reference.md` § Date Range Picker Filter). It lets the client pick arbitrary from/to dates, matching the rest of the product. Use a fixed numeric-days enum (7/14/30) ONLY when the client explicitly asks for preset buttons.
- **Numeric filters arrive as possibly-empty strings — NEVER type a filter placeholder as `{x:UInt32}`/`{x:Int32}`.** The frontend sends the raw value and an unset filter arrives as `""`, which cannot cast to a numeric type → the Lake rejects the statement with `SQL statement is not allowed` (403) at render. Read it as `String` and cast defensively with a fallback: `INTERVAL if(toUInt32OrZero({days:String}) = 0, 7, toUInt32OrZero({days:String})) DAY` (fallback = the filter's `default`); free-form numbers use `toInt32OrZero`/`toFloat64OrZero`. Details: `docs/filters-reference.md` § Numeric filters.
- Deployment has no `application_id` — join via `core_entities_scope.application_id = core_entities_application.app_id`.
- Full recipes: `docs/lake-query-recipes.md`. Column/table reference: `np_skill_read {name: "np-lake", path: "docs/SCHEMA.md"}`.
- Post-persist, verify the dashboard actually renders — see `docs/verification.md`.

## Authentication

The report is stored per-organization, resolved from the server's session. Before any API call, check
auth with `np_auth_status {}`. If there is no usable session, tell the user the server's credentials
need fixing (Platform Settings → API Keys). Never ask for a token in chat.

## Workflow

### 1. Understand / classify (Adaptive content discovery)
Restate what you understood, then classify the request:

- **specific** — names a subject AND at least one of {a named metric, a grouping ("by X"), a time
  range}. Example: "deployments last week by environment".
- **vague** — subject only. Example: "a deployments dashboard".

The classification decides how Step 3 gathers content. If anything about *what* to build is still
ambiguous after classifying, ask before going further — it is always cheaper to ask one question
than to build the wrong dashboard.

### 2. Check auth
`np_auth_status {}`. Stop if there is no session and tell the user the server's credentials need fixing.

### 3. Propose the plan and GET EXPLICIT CONFIRMATION (mandatory gate)
Gather the dashboard's content according to the Step 1 classification, then present a short plan and
**wait for the user's "yes"**:

- **specific request →** propose a complete default dashboard (KPIs + charts + a detail table)
  inferred from the subject, list its widgets and filters, and ask the user to confirm or tweak
  ("drop the donut", "add top apps"). A single round is expected when it is already right.
- **vague request →** first ask the user to pick from a menu of candidate widgets/metrics grouped
  as KPIs / trend / breakdowns / detail table (several may be chosen); let the user assemble the
  set; THEN present the assembled plan for confirmation.

The plan (either path) states, in the user's language:

- **Title** and a one-line description.
- **Widgets** you will build (e.g. "Total deployments KPI, success-rate KPI, deploys-per-day area
  chart, top-failing-apps table").
- **Filters** and their defaults (e.g. "environment — all; period — last 30 days").
- **Dashboard language:** ask **English or Spanish** (default English).
- **Visibility:** ask **user** (only you) or **organization** (whole org). Default `user` unless they say otherwise.

Example: *"I'll build a Deployments dashboard: 2 KPIs (total, success rate), a deploys-per-day area
chart, and a top-failing-apps table. Filters: environment (all) + period (30d). Language: English.
Visibility: user or organization? — confirm and I'll build it."*

Do NOT proceed to Step 4 until the user confirms. If they change something, update the plan and
re-confirm. This gate applies to create, update, and publish alike.

### 4. Design the definition
Compose the definition in the confirmed language and visibility. Shape (see `docs/json-schema-reference.md` for the full contract):

```json
{"name":"...","slug":"...","description":"...","schema":{"type":"object","properties":{}},"ui_schema":{"type":"VerticalLayout","elements":[]},"queries":{},"visibility":"user","category_id":null,"nrn_level":"organization"}
```

**Every `queries[*].target` MUST name a property that exists in `schema.properties`** — charts and
data-tables as `type: "array"` with `items.properties` (numeric columns typed `number`/`integer`),
KPIs as `type: "number"`. An undeclared target does not error: the result collapses to the first cell
of the first row and the widget renders blank. See `docs/json-schema-reference.md` § "The binding
contract", which also covers matching SQL aliases to the keys each widget reads.

Use `docs/widget-cookbook.md` for widget shapes and enrichment rules, `docs/filters-reference.md` for
filters, `docs/lake-query-recipes.md` for SQL. A dashboard that covers several independently-read
views belongs in tabs (`Categorization` + `Category`) rather than one long scroll — see
`docs/widget-cookbook.md` § "Pattern 12: Tabbed sections" for the shape and its four silent traps. Apply the enrichment rules (backgrounds, thresholds,
axis labels, chip formatters, section headers). To assign a category, the upstream skill lists
the report categories and picks a matching `id`; `needs CLI: report category listing` (no tool reaches
it). Ask the user for a category id if they have one, otherwise leave `category_id` null.

### 4.5 Idempotent pre-create check (new reports only)
Before creating a NEW report, list existing reports and look for a **same-slug** match — the slug
is derived deterministically from the title, so re-running the same request yields the same slug:
`np_list {entity: "report", filters: {visibility: "user", limit: 100}}`.

If a report with the same `slug` already exists, show it and ask the user: **update it in place
(`np_patch`)** or **create a distinct new report** (change the title so the slug differs).
Default to updating. Use only exact slug matching — never fuzzy subject matching, which collides.
This gate does not apply to an explicit `/np-report update <id>` (the id is already known).

### 5. Validate queries and show a checklist
Every query MUST be validated before it is persisted. **Run the binding check first** — it is static
(no Lake, no token) and catches what no amount of query running can: every `target` resolves to a
declared property of the right shape, and every data widget is targeted by some query. See
`docs/verification.md` § "Step 0". A binding failure caught here costs nothing; caught after
`np_create` it costs an `np_patch`.

Then show the user a per-query checklist as you go, e.g.:

```
Queries:
  [✓] total-deploys   — created, validated
  [✓] success-rate    — created, validated
  [✗] deploys-per-day — validation failed (fixing…)
```

For each query, run an EXPLAIN with `np_lake_query`. **Validate the EXACT statement you will
persist, minus its trailing `FORMAT JSON`** — never add anything the persisted query won't have. Run it
**twice**: once with every `{name:Type}` placeholder set to the filter's `default`, and **once with
every filter placeholder EMPTY (`""`)**. The empty run is mandatory: on first render the frontend
sends unset filters as `""`, and a numeric placeholder typed as `{x:UInt32}` passes the default run but
fails the empty run with `SQL statement is not allowed` — exactly the class of bug the empty run exists
to catch. If the empty run fails, fix the SQL (read numeric params as `String` + `toUInt32OrZero`/
`toInt32OrZero` with a fallback — see `docs/filters-reference.md` § Numeric filters), never the default.

```
np_lake_query {sql: "EXPLAIN SELECT count() AS total FROM core_entities_deployment FINAL WHERE _deleted = 0 AND created_at > now() - INTERVAL if(toUInt32OrZero({days:String}) = 0, 30, toUInt32OrZero({days:String})) DAY", params: {days: "30", environment: ""}}
np_lake_query {sql: <same statement>, params: {days: "", environment: ""}}   // what the FE sends on first render — MUST also pass
```

- **On failure** → fix the SQL and retry (max 2 rounds per query); if it still fails, **drop that
  widget**, mark it `[✗] removed` in the checklist, and note it in the final summary. Never persist a
  query that did not validate — an unvalidated query becomes a raw `SQL statement is not allowed` error
  in the user's dashboard.
- **If the Lake is unreachable / no auth** → tell the user validation was skipped and that
  queries are unverified; ask whether to persist anyway (do not silently save unverified queries).
- Persisted `source` is the plain `SELECT`/`WITH` (WITH the `FORMAT JSON`) — never the `EXPLAIN` form.

### 6. Persist (draft)
Writes: `np_create` / `np_patch` / `np_delete` go through only if this connection's token allows them.
Confirm with the user first (Step 3). The definition is the `body`.

- **New report:** `np_create {entity: "report", body: <definition>}` → take the returned `id`.
- **Modify existing (id known):** `np_read {entity: "report", id}`, merge the changes into the
  definition, then `np_patch {entity: "report", id, body: <changed fields or full definition>}`.
- **Listing:** `np_list {entity: "report", filters: {visibility, limit, offset}}`. The list omits
  `schema`, `ui_schema` and `queries`; `np_read` returns them. There is no `category_id` filter on
  the list operation; filter by `category_id` from the returned rows.

### 7. Post-persist render verification (mandatory before Confirm)
"Saved" is not "renders". Re-fetch the saved report (`np_read {entity: "report", id}`) and run the
verification in `docs/verification.md`: first the static **binding check** (every `target` resolves
and its shape matches its widget), then each query twice — once with every filter placeholder EMPTY
(what the FE sends on first load) and once with the defaults. Report the per-widget status table
(binding / ✓ renders / ⚠ empty / ✗ error) and the real KPI values the user will see.

- Any **✗ binding** means the widget renders blank however well the query runs — fix the schema and
  `np_patch`, then re-verify. A returning query is not evidence that its widget renders.
- Any **✗ error** means the dashboard is broken in the UI — fix the SQL and `np_patch` the report,
  then re-verify. Never declare a report done while a query errors.
- Apply the **empty / anomalous data guards** from `docs/verification.md`: explain 0-row widgets and
  extreme rates so a genuine result is never mistaken for a broken report.
- If the Lake is unreachable / the session is expired, say the render check was skipped and the
  report is unverified.

### 8. Confirm
Report the `id`, name, what it contains (filters, KPIs, charts, tables), any dropped widgets, and that
it is saved as a **draft** — publishing is `np_create {entity: "report/publish", id, body: {}}`
(a write: only after the user asks).

## Commands

- `/np-report <description>` — create a new report (draft).
- `/np-report list [--visibility <v>] [--category <id>]` — list reports.
- `/np-report show <id>` — read a report.
- `/np-report update <id> <change>` — modify an existing report.
- `/np-report delete <id>` — soft-delete a report.
- `/np-report publish <id>` — publish the current draft.
- `/np-report versions <id>` — list published versions.
- `/np-report categories` — list categories (`needs CLI: report category listing`).

All commands run through the `np_*` tools. See `docs/api-reference.md` for the exact calls.
