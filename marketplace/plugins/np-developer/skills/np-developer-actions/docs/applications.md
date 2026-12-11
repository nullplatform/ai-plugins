# Create Application

Create a new application inside a namespace.

An application is nullplatform's main deploy unit. Each has a code repository, a technology template, and organizational metadata defined by the organization.

---

## Prerequisite: git context

**BEFORE starting the flow**, find out whether the user's working directory is a git repository. This server has no shell: needs CLI: `git rev-parse --is-inside-work-tree`. Ask the user.

### If it IS a git repository → UNSUPPORTED CASE

Tell the user:

> "Creating a new application from an existing git repository is not supported yet by this skill. Creating an application generates a new repository, which conflicts with the current one. To create a new application, run this skill from a directory that is not a git repository."

**Do not continue the flow.**

### If it is NOT a git repository → continue

---

## @action Create an application

Creates a new application in a namespace.

### Mandatory flow

> Discovery (steps 0-4) uses `np_lake_query` / `np_list`. The write (step 7) uses `np_create`, which goes through only if this connection's token allows it.

> **Tip:** discovery queries that don't depend on a previous result are **independent**: issue them in parallel (e.g. templates and metadata_specification once you have the namespace).

#### Step 0: Resolve entities by name (lake)

If the user gives a name instead of an id:

```sql
-- Find application by name
SELECT app_id, app_name, application_slug, status, nrn
FROM core_entities_application FINAL
WHERE _deleted = 0 AND app_name ILIKE {term:String}
LIMIT 10
```

```sql
-- Find namespace by name
SELECT namespace_id, namespace_name, namespace_slug, status, nrn
FROM core_entities_namespace FINAL
WHERE _deleted = 0 AND namespace_name ILIKE {term:String}
LIMIT 10
```

Run with `np_lake_query {sql, params: {term: "%text%"}}`. If the lake is unavailable, use the next steps with `np_list`.

#### Step 1: Discover the hierarchy and pick the namespace

The only guaranteed datum at the start is the `organization_id`. Don't assume you know `account_id` or `namespace_id`: discover them.

1. `np_auth_status` → the organization the server is bound to.
2. `np_list {entity: "account", filters: {organization_id: "<org_id>", status: "active"}}`. One active account: use it. Several: ask the user.
3. `np_list {entity: "namespace", filters: {account_id: "<account_id>", status: "active", limit: 50}}`. Ask the user which namespace.

From the chosen namespace take `id`, `name`, `slug` and `nrn`. Step 2 needs the namespace `nrn`.

> **Lake alternative (preferred)**: one query resolves the whole hierarchy (replaces the three calls):
> ```sql
> SELECT a.account_id, a.account_name, n.namespace_id, n.namespace_name, n.namespace_slug, n.nrn
> FROM core_entities_account AS a FINAL
> JOIN core_entities_namespace AS n FINAL ON a.account_id = n.account_id
> WHERE a._deleted = 0 AND n._deleted = 0
> AND a.status = 'active' AND n.status = 'active'
> ORDER BY a.account_name, n.namespace_name
> LIMIT 50
> ```

#### Step 2: Available templates

`np_list {entity: "template", filters: {limit: 200, target_nrn: "<namespace_nrn>", global_templates: true}}`

`namespace_nrn` is the namespace NRN (e.g. `organization=X:account=Y:namespace=Z`).

Show the user the available templates:

| # | Name | Tags | ID |
|---|------|------|----|

Notes:
- `global_templates=true` includes nullplatform's global templates besides the org's
- Templates with `status: "inactive"` must NOT be shown
- Templates with `organization` and `account` are org-specific
- Templates with `organization: null` are nullplatform globals

> **Lake**: find a template by name:
> ```sql
> SELECT template_id, name, status
> FROM core_entities_technology_template FINAL
> WHERE _deleted = 0 AND status = 'active' AND name ILIKE {term:String}
> LIMIT 20
> ```
> Note: the lake has no `target_nrn` visibility filter. Validate availability with `np_list` afterwards.

#### Step 3: Metadata specification

Metadata is **organization-specific**. Each org defines which extra fields an application needs at creation (e.g. business unit, PCI compliance, SLO, owner).

Get the formal schema with fields, types, enums and required fields:

`np_list {entity: "metadata/metadata_specification", filters: {entity: "application", nrn: "<namespace_nrn>", merge: true}}`

The response holds a JSON Schema in `results[].schema` with:
- `required`: mandatory fields
- `properties`: each field with `type`, `description`, and optionally `enum` (valid values)

Example response:

```json
{
  "results": [{
    "schema": {
      "required": ["businessUnit", "pci", "slo", "applicationOwner"],
      "properties": {
        "businessUnit": {
          "type": "string",
          "description": "The business unit responsible for the service",
          "enum": ["Credits", "Payments", "OnBoarding", "KYC", "Money Market"]
        },
        "pci": {
          "type": "string",
          "description": "Whether the service is PCI compliant",
          "enum": ["Yes", "No"]
        },
        "slo": {
          "type": "string",
          "description": "Service Level Objective classification",
          "enum": ["Critical", "High", "Medium", "Low"]
        },
        "applicationOwner": {
          "type": "string",
          "description": "The lead of the application",
          "enum": ["John Doe", "Jane Smith", "..."]
        }
      }
    }
  }]
}
```

If `results` is empty, the organization requires no metadata for applications.

> **IMPORTANT**: the metadata specification lives in the metadata microservice, which the tools reach as the `metadata/…` entities (`metadata/metadata_specification`). See `np-api` `docs/metadata.md` (`np_skill_read {name: "np-api", path: "docs/metadata.md"}`).

#### Step 4: Repository URL

The repository is generated following the pattern:

```
https://github.com/<git_org>/<namespace_slug>-<app_slug>
```

Where:
- `git_org`: the GitHub organization configured in the account (e.g. `acme`)
- `namespace_slug`: namespace slug (e.g. `demos`)
- `app_slug`: slug generated from the app name (e.g. `test-app-discovery`)

The user can choose:
- **New repository**: created automatically from the template
- **Import existing code**: the user gives an existing repo URL

For "new repository", build the URL with the pattern. For "import existing code", ask for the URL.

#### Step 5: Ask the user

Confirm:
1. **Name** of the application
2. **Template** to use
3. **Repository**: new or import (if import, ask for the URL)
4. **Metadata**: values for the organizational fields

#### Step 6: Confirm with the user

Show a friendly summary. Do NOT show technical details (tool, JSON). The user only needs to understand what will happen.

Example:

> I'll create the application **orders-api** with:
> - **Namespace**: Demos
> - **Template**: Next.JS Build Coverage & Vulnerabilities scan
> - **Repository**: https://github.com/acme/demos-orders-api
> - **Business Unit**: OnBoarding
> - **PCI**: No
> - **SLO**: Critical
> - **Owner**: Michael Johnson
>
> Confirm?

Ask for explicit confirmation.

#### Step 7: Execute

`np_create {entity: "application", body: {...}}` (needs this connection's token to allow it):

```json
{
  "name": "<app_name>",
  "namespace_id": <namespace_id>,
  "template_id": <template_id>,
  "repository_url": "<repo_url>",
  "metadata": {
    "application": {
      "field1": "value1",
      "field2": "value2"
    }
  }
}
```

#### Step 8: Verify

`np_read {entity: "application", id: "<app_id>"}`

The application goes `creating` → `active`.

If `status: "active"`:
- Show id, name, slug, repository_url
- Continue to step 9 (clone the repository)

If `status` is not `active` after ~30 seconds:
- Check `messages` in the response
- Repository creation in GitHub may have failed
- Check approvals and entity hooks (steps 8a and 8b)

##### Step 8a: Check approvals

If the application stays in `creating` or `pending`, it may need approval:

`np_list {entity: "approval", filters: {nrn: "<application_nrn>", entity_name: "application", entity_action: "create"}}`

If an approval is pending, interpret it with the same logic as `scopes.md` (full `status` + `execution_status` table).

##### Step 8b: Check entity hooks

If the application is stuck with no apparent approval, an entity hook may be blocking. Take the hooks that apply to application creation (`entity: "application"`, `on: "create"` or `"after_create"`); if any has `status: "recoverable_failure"` or `"failed"`, tell the user a hook is blocking the creation and show its details.

`needs CLI: listing the entity hook instances of an NRN` — no tool does it yet (only `np_read {entity: "entity_hook", id}` when you know the hook id, and `np_list {entity: "entity_hook/action", …}` for the hook actions configured). If the hook id is not known, tell the user to check the hooks in the UI.

#### Step 9: Clone the repository and preserve .claude/

Once the application is `active`, the new repository is cloned into the current working directory keeping the `.claude/` folder with the skills. needs CLI: git and local files. Return this to the user to run (confirm first):

```
# 1. back up .claude/, 2. clone into the (empty) directory, 3. restore .claude/, 4. commit and push
CLAUDE_BACKUP=$(mktemp -d) && cp -r .claude "$CLAUDE_BACKUP/"
git clone <repository_url> .
cp -r "$CLAUDE_BACKUP/.claude" . && rm -rf "$CLAUDE_BACKUP"
git add .claude/ && git commit -m "Add Claude skills configuration" && git push
```

> **IMPORTANT**: `git clone` needs the directory to be empty (except `.claude/`). If there are other files, the user must clean the directory first.

### Body fields

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `name` | string | Yes | Unique name within the namespace |
| `namespace_id` | number | Yes | Namespace where the app is created |
| `template_id` | number | Yes | Technology template id |
| `repository_url` | string | Yes | Repository URL (new or existing) |
| `metadata` | object | Depends on org | Organizational fields (business unit, PCI, etc.) |

### Typical body

```json
{
  "name": "My New Api",
  "namespace_id": 3,
  "template_id": 1220542475,
  "repository_url": "https://github.com/acme/demos-my-new-api",
  "metadata": {
    "application": {
      "businessUnit": "Payments",
      "pci": "No",
      "slo": "High",
      "applicationOwner": "Jane Smith"
    }
  }
}
```

### Response

- `id`: numeric application id
- `name`: application name
- `status`: `creating` → `active`
- `slug`: slug generated from the name
- `namespace_id`: namespace id
- `template_id`: template used
- `repository_url`: repository URL
- `nrn`: full NRN (organization=X:account=Y:namespace=Z:application=W)
- `metadata`: organizational metadata

### Prior reads

- Accounts: `np_list {entity: "account", filters: {organization_id, status: "active"}}`
- Namespaces: `np_list {entity: "namespace", filters: {account_id, status: "active", limit: 50}}`
- Templates: `np_list {entity: "template", filters: {limit: 200, target_nrn, global_templates: true}}`
- Metadata specification: `np_list {entity: "metadata/metadata_specification", filters: {entity: "application", nrn, merge: true}}`
- Verify: `np_read {entity: "application", id: "<new_app_id>"}`

### Notes

- Unlike services and links, application creation is a **single create** (no separate action)
- The application stays `creating` briefly while the repository is created in GitHub
- `slug` is generated from `name` (lowercase, spaces → hyphens)
- `template_id` decides which files are copied into the new repository
- `metadata` fields are **organization-specific** and vary between orgs
- If no `metadata` is sent and the org requires it, creation may fail or stay incomplete
- `auto_deploy_on_creation` defaults to `false`
- Monorepos: use `is_mono_repo: true` and `repository_app_path: "<path>"`
