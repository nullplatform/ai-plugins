---
name: np-developer-actions
description: This skill should be used when the user asks to "create a scope", "deploy an application", "manage parameters", "create an app", "trigger a build", "create a release", "link a service", or needs to perform day-to-day developer operations on nullplatform entities via the API.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "read the repo's local .np/application.yaml (project context): ask the user for the application instead"
    - "git: check whether the working directory is a repo, clone the new application's repository, commit .claude/ (applications.md, step 9): return the commands for the user to run"
    - "HTTP GET to a scope's public domain + health check path (deployments.md, steps 10c and 11a): ask the user to check it"
    - "kubectl against the cluster to read agent logs (scopes.md, one diagnostic row): ask the user"
    - "list the entity hook instances of an NRN (GET /entity_hook?nrn=…&entity_name=…; applications.md, deployments.md, scopes.md): np_read one hook by id, or the user checks the hooks in the UI"
    - "list the scope capabilities an application can configure (GET /capability?nrn=<app_nrn>&target=scope; scopes.md, step 3): take them from an existing scope and np_describe"
    - "ask whether an approval can be executed (GET /approval/{id}/can_execute; deployments.md, scopes.md): read execution_status and its age from the approval"
    - "ask for manual review of a checklist (POST /approval/{id}/checklist/ask-for-manual with a reason; deployments.md, step 10a-CHK): the user does it from the nullplatform UI"
  drop:
    - scripts/action-api.sh
---

# np-developer-actions

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Developer operations on nullplatform: create scopes, deploy, manage parameters, services and links.
Each operation is a multi-step flow with discovery, confirmation and verification.

Writes (`np_create`, `np_update`, `np_patch`, `np_delete`) go through only if this connection's token allows them. If the platform refuses one, stop and give the user the body you would have sent.

## Project context

Before resolving which application, namespace or account a task targets, apply the `np-api` pre-flight (`np_skill_read {name: "np-api"}`, section "Pre-flight: project context"). The repo's `.np/application.yaml` is a local file: needs CLI: read local file. Without it, take the ids the user gives you, or resolve a name with the lake (see below). If the user names another app in the session, use that one.

## When to use

- **Create an application** (new app with template and repository in a namespace)
- **Create a service** (provision infrastructure: database, queue, cache, etc.)
- **Create a scope** (deployment environment/target) in an application
- **Deploy** (create or update a deployment in a scope)
- **Create or change parameters** (environment variables) of an application or scope
- **Link an existing, available service** to an application
- **Run a custom action** on a service or link (ad-hoc operations defined by the platform team)

## Operations

| Operation | Doc (`np_skill_read {name: "np-developer-actions", path}`) | Description | Requirements |
| --- | --- | --- | --- |
| Create application | `docs/applications.md` | New application with template and repository in a namespace | Active account and namespace; working directory is not a git repo |
| Create service | `docs/services.md` | Provision infrastructure (DB, queue, cache, etc.) | Owner application exists; service specification available in the org |
| Create scope | `docs/scopes.md` | Create a scope: discover types, dimensions, capabilities | Active application |
| Deploy | `docs/deployments.md` | Create a deployment choosing build/release and target scope | Active scope **with `asset_name` set**; successful build; active release |
| Manage parameters | `docs/parameters.md` | Create, change and delete environment variables | Application or scope the parameters apply to |
| Link service | `docs/service-links.md` | Link an existing, available service to an application | Service `active`; service `linkable_to` includes the app NRN; link specification available |
| Run custom action | `docs/custom-actions.md` | Custom actions on services or links | Active entity; action specification defined |

`docs/actions-overview.md` has the map of tool calls per operation.

**Read the doc for the operation BEFORE executing.** The flows have mandatory discovery reads through `np_lake_query` and/or `np_list` / `np_read`.

Finding the API shape of an operation (what the old `search-action` / `describe-action` did): `np_describe {query: "<term>"}` or `np_describe {entity, include_body_schema: true}`. The docs above hold the flow-level knowledge.

---

## CRITICAL RULE: confirm before EVERY write

Before any `np_create` / `np_update` / `np_patch` / `np_delete`, tell the user:
1. **WHAT** you will do (tool + entity + full body)
2. **WHY** (the reason for the change)

Example: "I will call `np_create {entity: "scope"}` with body `{...}` to create a 'staging' scope in application <app_id> with dimension environment=staging. Proceed?"

## IMPORTANT RULE: read sources

Two complementary read sources:

| Need | Use | Why |
|---|---|---|
| Find an entity by name/pattern | `np_lake_query` | The API has no name search |
| List entities with cross-entity context | `np_lake_query` | One JOIN replaces N+1 API calls |
| Audit (who created/changed something) | `np_lake_query` | `audit_events` exists only in the lake |
| Verify current state before writing | `np_list` / `np_read` | Transactional, real-time |
| Dynamic schemas (scope types, action specs, metadata specs) | `np_list` / `np_read` | Not in the lake |
| Full NRN of an entity | either | Both have it |

**Fallback**: if the lake is unavailable, every flow still works with `np_list` / `np_read` alone.

Lake SQL rules (`np_lake_query {sql, params}`):
- ALWAYS use `FINAL` on tables (dedups by `_version`)
- ALWAYS use `WHERE _deleted = 0` (except `audit_events`, which has no such field)
- ALWAYS use `LIMIT`
- In JOINs: `FROM table AS alias FINAL` (alias BEFORE FINAL)
- The organization filter is automatic (don't add `WHERE organization_id = ...`)
- Service tables use UUID ids (compare as string)
- Bind values with `{name:Type}` placeholders and `params` (e.g. `ILIKE {term:String}` with `params: {term: "%orders%"}`)

---

## Authentication

`np_auth_status` says whether the server has a session and which organization it is bound to. If it fails, the server's credentials (API key / token) must be fixed by whoever runs the server; you cannot set them. Write operations need an API key with write permissions for the organization.

## Direct operation requests

For "create scope in application 123", "deploy to scope 456", "create parameter DATABASE_URL": **go straight to the matching doc** and follow the flow. No need to call `np_describe` first if the operation is documented.

## General flow of an operation

1. **Discovery**: lake for name/pattern/cross-entity context; `np_list` / `np_read` for dynamic schemas and real-time verification.
2. **Ask**: ask the user to choose among the options found.
3. **Confirm**: show the full body and ask for confirmation.
4. **Execute**: the write tool with the confirmed body.
5. **Verify**: read the state after execution and diagnose if it failed.

## Anti-patterns

| Bad | Why | Good |
|---|---|---|
| Execute without discovery | You don't know the available options | Query the lake and/or `np_list` first |
| Assume ids or values | They may be wrong | Query with `np_lake_query` or `np_list` / `np_read` |
| Execute without confirming | The user approves every write | Always confirm |
| Skip post-execution verification | The operation can fail silently | Always verify status |
| Create a service or link without reading its specification's action specifications | It can stay `pending` forever (the `create` action never created, or no `create` action and no `"status": "active"`), or go `active` with nothing provisioned | Read the `create` action first: `docs/services.md` → "Who triggers the create" |
| Search by name with `np_list` | The API has no search: fetch-all + filter | Lake with ILIKE |
| N+1 API calls for cross-entity data | Slow and fragile | Lake with JOINs |

---

## UI links

Base URL: `https://{org_slug}.app.nullplatform.io`

Get `org_slug` from the organization (e.g. `acme`). Take ids from the NRN.

| Entity | URL |
|---|---|
| Application | `/account/{account_id}/namespace/{namespace_id}/application/{app_id}` |
| App services | `.../application/{app_id}/service?services-tab=ownedByApp` |
| Service detail | `.../application/{app_id}/service/{service_uuid}/details` |
| Parameter | `.../application/{app_id}/parameter/{param_id}/edit` |
| Build | `.../application/{app_id}/build/{build_id}` |
| Release | `.../application/{app_id}/release/{release_id}` |
| Logs | `.../application/{app_id}/log` |
| Performance | `.../application/{app_id}/performance` |

Given NRN `organization=1:account=2:namespace=3:application=4`:
→ `https://acme.app.nullplatform.io/account/2/namespace/3/application/4`

**Always include the UI link** when showing an entity to the user.
