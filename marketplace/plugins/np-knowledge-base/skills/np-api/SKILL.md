---
name: np-api
description: This skill should be used when the user asks to "query the nullplatform API", "check authentication", "fetch API data", "search endpoints", "describe an endpoint", "set up project context", "which application is this repo", "pin this repo to an application", mentions a .np folder, or needs to make any programmatic call to nullplatform. Finds the operation for a request and runs it through the nullplatform MCP tools.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "reading the repo's .np/ directory (project context) and writing .np/application.yaml (local files)"
    - "git: the repo's remote URL and path inside the repo, used to match a repository to an application"
    - "include_messages on /service/{id}/action/{id}: the OpenAPI does not declare it, so np_read does not forward it; use the list form"
    - "GET /entity_hook (list of hook instances) — only /entity_hook/{id} is in the public API catalog"
    - "GET /capability?nrn=&target=scope — scope capability schemas"
    - "GET /organization (list), /nrn/{nrn}/available_profiles, /metadata/{entity}?id=a,b (multi-read), /notification/{id}/result, /scope/{id}/runtime_configuration (assign/remove)"
    - "GET /approval/{id}/can_execute — check whether an approved action can be started"
    - "GET /telemetry/instance — the pods of a scope"
    - "GET /application/{app_id}/service/{service_id}/link/{link_id} and …/action — a link and its actions nested under application and service (link and link/action cover it)"
    - "log filters q/end_time/deploy/instance/container and metric period/dimensions/minutes (np_logs and np_metrics take fewer params)"
    - "editing this skill's docs in the repo (Document New Endpoints)"
  drop:
    - docs/project-context.md
    - scripts/np-context.sh
    - scripts/np-context_test.sh
    - scripts/allowlist_checklist_test.sh
    - scripts/allowlist_report_test.sh
    - scripts/allowlist_communications_test.sh
    - scripts/agent_helpers_test.sh
    - scripts/list_all_providers.sh
---

# np-api

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Skill to explore and query the Nullplatform API through this server's tools. Authentication,
base URLs, token exchange and pagination are the server's job: there is nothing to configure
or run.

## Tools this skill uses

| Need | Tool |
|------|------|
| Session, organization id | `np_auth_status` |
| Find an endpoint, its parameters, its body schema | `np_describe {query}` or `np_describe {entity, include_body_schema: true}` |
| Read one entity | `np_read {entity, id}` (nested paths: `params: {<name>: …}`) |
| List a collection | `np_list {entity, filters, params}` |
| Counts, aggregates, cross-entity questions | `np_lake_query {sql, params}` (see `skills/np-lake`) |
| Logs / metrics of a scope | `np_logs {application_id, scope_id, …}` / `np_metrics {application_id, scope_id, …}` |
| Writes | `np_create` / `np_update` / `np_patch` / `np_delete` |
| Docs and concepts | `np_docs_search {query, section?}` |

Writes go through only if this connection's token allows them. Before any write, show the user
what will be sent and get a yes.

`entity` is the resource name from the public API (`application`, `scope`, `service/action`,
`notification/channel`, …), not a URL. NRNs go in as-is; the server encodes them. Filters the
operation does not declare are ignored and reported back: when that happens, filter the
returned list yourself and say so.

## Pre-flight: project context (`.np/`)

A repository may carry `.np/application.yaml`; its `nullplatform.*` values are the session
defaults (`application_id`, `namespace_id`, `account_id`, `base_url`), so "which application?"
is not asked. `needs CLI: reading .np/ and the git remote` — this server cannot read local
files. If the client can read files, read every file in `<repo root>/.np/` (any file counts;
nothing is validated). Otherwise ask the user for the application (id, UI link or name) and
resolve it with `np_list {entity: "application", filters: {…}}` or `np_read {entity: "application", id}`.

`.np/` is guidance, not a lock: when the user names another application, namespace, account or
organization, follow the user. If the application it points to answers 404, say so once and
ignore the defaults for that task. Without `.np/`, suggest nothing up front; offer to save it
only after a task resolved a concrete application (see `context init`).

## Commands

| Command | Purpose | Tool |
|---------|---------|------|
| `/np-api` | Entity map and relationships | `np_skill_read {name: "np-api", path: "docs/concepts.md"}` |
| `/np-api check-auth` | Verify authentication | `np_auth_status` |
| `/np-api search-endpoint <term>` | Search endpoints | `np_describe {query: "<term>"}` |
| `/np-api describe-endpoint <endpoint>` | Endpoint documentation | `np_describe {entity: "<entity>", include_body_schema: true}` |
| run an operation | Execute a request | find it with `np_describe {query: "<term>"}` / `np_describe {entity: "<entity>"}`, then `np_list` / `np_read` to read; `np_create` / `np_update` / `np_patch` / `np_delete` for writes |
| `/np-api context` | Show the project context | needs CLI: reading `.np/` |
| `/np-api context init [<ui-link> \| <application-id>]` | Generate `.np/application.yaml` | below |

### check-auth

`np_auth_status` reports whether the session is usable, which organization it is bound to and
how the credential was resolved (never the credential). On failure the credential of this
server must be fixed by whoever runs it; the agent cannot set one. The organization id it
returns is the start of the discovery chain (`docs/concepts.md`, Bootstrap).

### search-endpoint / describe-endpoint

`np_describe {query: "create scope"}` ranks operations by keywords; `np_describe {entity:
"scope"}` lists every operation of an entity with its path, query and path params;
`include_body_schema: true` adds the request body schema (large, use it before a write). The
documents under `docs/` add navigation between entities and gotchas the schema does not have.

### Run an operation

Find the operation with `np_describe {query: "<term>"}` or `np_describe {entity: "<entity>"}`,
then call the matching tool: the scopes of an application are
`np_list {entity: "scope", filters: {application_id: "1"}}`; one scope is
`np_read {entity: "scope", id: "5"}`. Use only parameters `np_describe` lists. The
response has `paging` and `results`; pass `limit` / `offset` in `filters` to page.

### context init

Goal: return the `application.yaml` for the application this repository belongs to; the user
saves it at `<repo root>/.np/application.yaml` (`needs CLI: writing a local file`).

1. **Hints.** The git remote is `needs CLI: git`; ask the user to paste it. Normalize it
   (host lowercased; credentials, port, `.git` and trailing slash removed; `git@host:org/repo`
   and `ssh://` become `https://host/org/repo`; path case kept). Then look for applications
   whose `repository_url` equals it: `np_list {entity: "application", filters: {repository_url: "<canonical>"}}`.
   If the filter is reported as ignored, list by `namespace_id` and compare `repository_url`
   yourself. Several applications can share a URL in a monorepo: each has its own
   `repository_app_path`; ask the user for the current directory to pick one.
2. **Ask which application** unless the user already gave a UI link
   (`https://<org>.app.nullplatform.io/account/<a>/namespace/<n>/application/<id>`, any trailing
   route is fine) or an id. One option per candidate, `<name> (<id>)`; recommended first when one
   candidate matches. An answer that is none of those: say it was not understood and ask again.
3. **Build the YAML.** `np_read {entity: "application", id}`; take account and namespace from
   its NRN (the NRN wins over a link that disagrees; say so), `repository_url`, and
   `repository_app_path` only when `is_mono_repo` is true. `base_url` is the link's origin, else
   `https://<organization slug>.app.nullplatform.io`. A 404 or no access: stop and say so.

   ```yaml
   version: 1
   repository:
     name: acme/payments-api                    # <org>/<repo> from the canonical URL
     url: https://github.com/acme/payments-api  # canonical https form
     app_path: services/payments                # only for monorepo applications
   nullplatform:
     base_url: https://acme.app.nullplatform.io
     account_id: "2"
     namespace_id: "3"
     application_id: "4"
     application_slug: payments-api             # human-readable, not used for lookups
   ```

   IDs are strings. `base_url` is also the prefix of UI links
   (`<base_url>/account/<a>/namespace/<n>/application/<id>`).
4. **Confirm.** Show the YAML and ask the user to confirm before they save it. If a file already
   exists with different content, the user decides whether to overwrite.

Offering `.np/` after a task: only when the task resolved a concrete application, this
repository's remote is that application's `repository_url` (and, in a monorepo, the current
directory is its `repository_app_path`), and once per session. Anything else — different
repository, no remote, unknown application — say nothing. That match needs the git remote:
`needs CLI: git`.

### resend-notification → redirect

Moved to `/np-service-craft resend-notification <id> [channel_id]` (it needs the admin API
key). Tell the user to use it. Read-only search and results stay here:

- search: `np_list {entity: "notification", filters: {nrn: "<nrn>", source: "service"}}`
- delivery result per channel: `np_list {entity: "notification", filters: {nrn: "<nrn>", include_results: true}}`
  and take the entry by id (`np_read notification` forwards no `include_results`;
  `needs CLI: reading the delivery result of one notification` — no tool does it, the list carries it)

## Catalog questions belong to `/np-catalog`

The catalog API is a different surface from the control plane documented here:
schema-driven specifications and instances, facets, relevance ranking, relation traversal.
Route to **`skills/np-catalog`** (`np_skill_read {name: "np-catalog"}`), served here by
`np_kb_read` / `np_kb_propose`, whenever the question is about catalog records — "give me the
deployment analysis", "what shipped last month", "which records mention X", "how should I model
this as specifications and relations" — even when the user never says "catalog". This skill
still owns the control plane: applications, scopes, deployments, builds, releases, services,
notifications, parameters.

## Recommended flow

1. `np_skill_read {name: "np-api", path: "docs/concepts.md"}` for the entity map.
2. `np_describe {query: "<term>"}` to find the endpoint.
3. `np_describe {entity: "<entity>"}` for its parameters.
4. `np_list` / `np_read` to execute.

Checklist before a call:
- [ ] Did I confirm the entity exists with `np_describe`?
- [ ] Did I use only parameters it lists, not inferred ones?

## Anti-patterns

| Bad | Why | Good |
|-----|-----|------|
| `np_read {entity: "scope", id: "123"}` without knowing the entity | Assuming the endpoint exists | `np_describe {query: "scope"}` first |
| `np_list {entity: "scope", filters: {application_id: "X", provider: "…"}}` | Assuming query params | `np_describe {entity: "scope"}` first; an undeclared filter is ignored |
| Inferring endpoints from JSON responses | The API may not follow REST conventions | Verify with `np_describe` |

## Agent dumps and kubectl through the agent

The three helper scripts (`deploy-agent-dump.sh`, `scope-agent-dump.sh`, `agent-kubectl.sh`)
are one call: `np_create {entity: "controlplane/agent_command", body: {…}}`, described in
`docs/agent-commands.md`. The `nrn` in the body is required (the entity's NRN or `organization=<org_id>`). It only reads, but it is a POST: it needs this connection's token to allow it, and confirm with the user first. `kubectl` straight at a cluster is `needs CLI: kubectl`.

## Document new endpoints

When the user asks to document an endpoint, the agent can return the section for the user to
add to the matching `docs/*.md` in the skill repo (`needs CLI: editing repo files`). Format:

```markdown
## @endpoint <entity> (<action>)

Brief description of what it does.

### Parameters
- `param1` (path|query, required|optional): Description

### Response
- `field1`: Description

### Navigation
- **→ entity**: `field` → `np_read {entity: "<other entity>", id}`
- **← from**: `np_list {entity: "<entity>", filters: {<filter>: "<id>"}}`

### Example
np_read {entity: "<entity>", id: "123"}

### Notes
- Non-obvious behaviors
- Common errors
```

The `## @endpoint` line is the marker the original CLI used to extract documentation.

## Generate session report

When the user asks "generate an np-api report" or "np-api report":

1. **Extract conversation activity**: user prompts (summarized), every tool call made with
   this skill (tool and arguments), the result of each (success/failure), decisions taken.
2. **Activity table**:

   | Secs | Action | Content | Successful |
   |------|--------|---------|------------|
   | 0 | prompt | User prompt summary | - |
   | N | np-api | Tool call made | ✓ / ✗ |

3. **Errors**: for each failed call, the call, what it returned, the cause (user error vs
   documentation error) and, if documentation, the file, line and change.
4. **Improvements**: a list `- [ ] file.md:line - change` for `docs/*.md`.

## Reference documents

`np_skill_read {name: "np-api", path: "docs/<file>.md"}`: `concepts`, `applications`, `builds`,
`deployments`, `scopes`, `services`, `parameters`, `dimensions`, `metadata`, `nrn`,
`entity-hooks`, `runtime-configuration`, `workflows` (approvals, notifications, templates,
reports, users), `infrastructure` (organization, account, namespace, provider, agent),
`api-keys`, `telemetry`, `agent-commands`.
