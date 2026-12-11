# Links

Operations to link existing services to an application.

Writes (`np_create`, `np_delete`) go through only if this connection's token allows them. Confirm with the user first.

A **link** connects a service (database, message queue, MCP, etc.) with an application, exporting parameters (credentials, URLs, etc.) as environment variables in the scopes that match the link's dimensions.

## Prioritization model

When presenting available services to the user, prioritize:

1. **Owned & unlinked** → HIGHEST priority. Services the application created but hasn't linked yet.
2. **Available (not owned)** → second. Services of other applications available to link. Prioritize those matching what the user asked (by name, category, dimensions).
3. **Already linked** → low. Show as reference; the user probably doesn't want to re-link them.

---

## @action Link a service

Links an existing, available service to an application.

### Mandatory creation flow

**IMPORTANT**: linking a service needs prior discovery to identify available services and their characteristics. Do NOT assume service ids or dimensions.

> Discovery (steps 1-6) uses `np_lake_query` / `np_list` / `np_read`. The write (step 9) uses `np_create`.

> **Tip:** the discovery steps are **independent** queries (available services, existing links, link specifications, action specs, dimensions): issue them **in parallel**.

#### Step 1: Application data

`np_read {entity: "application", id: "<app_id>"}`

From the NRN take `organization_id`, `account_id`, `namespace_id`. The application's full NRN is used as the link's `entity_nrn`.

#### Step 2: Available services (with prioritization)

> **Lake alternative (preferred)**: one query combining services + existing links:
> ```sql
> SELECT s.id AS service_id, s.name, s.slug, s.status,
>        ss.name AS spec_name,
>        l.id AS link_id, l.status AS link_status
> FROM services_services AS s FINAL
> JOIN services_service_specifications AS ss FINAL ON s.specification_id = ss.id
> LEFT JOIN services_links AS l FINAL ON l.service_id = s.id
>   AND l._deleted = 0 AND l.deleted_at IS NULL
>   AND l.entity_nrn LIKE {app_pattern:String}
> WHERE s._deleted = 0 AND s.deleted_at IS NULL
> AND s.nrn LIKE {account_pattern:String}
> ORDER BY s.name LIMIT 50
> ```
> with `params: {app_pattern: "%application=<app_id>%", account_pattern: "%account=<account_id>%"}`. Services with an empty `link_id` are available to link; with `link_id`, already linked.

**Fallback via the API**: two parallel calls:

- All services available to this application (type=dependency): `np_list {entity: "service", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>", type: "dependency", limit: 100}}`
- Links already in this application: `np_list {entity: "link", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>"}}`

**CRITICAL NOTE**: to get the full list of available services (matching the UI's "Available" tab), filter with the NRN **at application level**. An account- or namespace-level NRN returns fewer results.

#### Step 3: Classify and prioritize services

With the step 2 results, classify each service:

```text
For each service in available services:
  - If service.entity_nrn contains the app NRN AND its service_id is NOT in existing links:
    → Category: "Owned (unlinked)" - PRIORITY 1
  - If service.entity_nrn does NOT contain the app NRN AND its id is NOT in existing links:
    → Category: "Available" - PRIORITY 2
  - If its id IS in existing links (via the link's service_id):
    → Category: "Already linked" - informational only
```

**NOTE**: the owned vs available classification is informational for the user. What decides the `status` to send in the create is the link specification's `use_default_actions` field (see "Status and link activation").

Show the user the prioritized list with:

| # | Name | Category | Status | Type | Dimensions |
|---|------|----------|--------|------|------------|

Where:
- **Category**: the classification (e.g. "Database / Relational", "Messaging / Queue", "MCP Exposer")
- **Type**: from the service's `selectors.category` and `selectors.sub_category`
- **Dimensions**: from the service's `dimensions` (e.g. environment=production, country=argentina)

If the user asked for something specific (e.g. "link the database"), filter the list by name or category.

#### Step 4: Ask which service to link

Ask the user, showing the prioritized services (max 4 options per question). If more than 4, group by category or show the most relevant first.

#### Step 5: Service details and link specification

Two parallel reads:

- Chosen service: `np_read {entity: "service", id: "<service_id>"}`
- Link specifications (to get the link's specification_id): `np_list {entity: "link_specification", filters: {nrn: "organization=<org_id>:account=<acc_id>"}}`

From the service take:

- `dimensions`: the service's dimensions (the link should match one of them)
- `attributes`: service attributes (host, port, etc.)
- `specification_id`: to match the right link specification

From the link specifications, choose the one for the service type (match the service's `specification_id` with the link_specification's `specification_id`).

**If the link specification has `use_default_actions: true`**, also get the action specifications:

`np_list {entity: "link_specification/action_specification", params: {linkSpecificationId: "<link_spec_id>"}}`

From the action specifications keep the `type: "create"` one. Its `parameters.schema` defines the **input parameters** of the provisioning action (equals the UI form, e.g. read/write/admin permissions for database-user).

For a general guide on reading an action spec `parameters.schema` (required, default, enum, oneOf, etc.), see `services.md` → "How to read an action spec `parameters.schema`". The same rule applies here: **copy the keys verbatim from the schema, without normalizing spelling**: schemas can have intentional or inherited typos (e.g. a badly formed plural) that must be respected when building the body, or the backend silently ignores the field and applies defaults.

#### Step 6: Available dimensions

`np_list {entity: "dimension", filters: {nrn: "organization=<org_id>:account=<acc_id>"}}`

Compare the service's dimensions with the available ones to propose valid values.

#### Step 7: Ask link name, dimensions and parameters

Ask the user:

1. **Link name**: suggest `lnk <service-slug>` as convention
2. **Dimensions**: propose the service's dimensions as default. The user can adjust them.
3. **Action parameters** (only if `use_default_actions: true`): present the fields of the CREATE action spec's `parameters.schema` with their defaults (e.g. read/write/admin permissions for database-user)

#### Step 8: Confirm with the user

Show the full bodies to send:

**Link specs with `use_default_actions: false`** (one request):
- **WHAT**: `np_create {entity: "link"}` with body (includes `"status": "active"`)
- **WHY**: "To link service X to application Y, exporting its parameters as environment variables"

**Link specs with `use_default_actions: true`** (two requests):
- **WHAT**: `np_create {entity: "link"}` + `np_create {entity: "link/action"}`
- **WHY**: "To link service X to application Y and provision resources (e.g. DB user)"

Ask for explicit confirmation.

#### Step 9: Execute

**Link spec with `use_default_actions: false` (one request):**

`np_create {entity: "link", body: {...}}`:

```json
{
  "name": "lnk <name>",
  "service_id": "<service_id>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "dimensions": {},
  "specification_id": "<link_specification_id>",
  "status": "active"
}
```

**Link spec with `use_default_actions: true` (two sequential requests):**

Request 1, create the link (no status: it stays `pending`): `np_create {entity: "link", body: {...}}`

```json
{
  "name": "lnk <name>",
  "service_id": "<service_id>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "dimensions": {},
  "specification_id": "<link_specification_id>"
}
```

Request 2, create the provisioning action (using the `link_id` from the previous response): `np_create {entity: "link/action", params: {linkId: "<link_id>"}, body: {...}}`

```json
{
  "name": "create-<link-slug>",
  "specification_id": "<create_action_spec_id>",
  "parameters": { <fields of the CREATE action spec schema> }
}
```

Request 2 body fields:
- `name` (string, required): `"create-<slug>"` where slug is the link name in kebab-case
- `specification_id` (uuid, required): id of the `create` action specification (from step 5)
- `parameters` (object, required): values of the CREATE action spec's `parameters.schema` fields

**IMPORTANT**: without request 2, the link stays `pending` indefinitely. The external agent watches actions in `pending`/`in_progress` and processes them.

#### Step 10: Verify after creation

`np_read {entity: "link", id: "<link_id>"}`

If the status is not `active`, review the link's actions to diagnose: `np_list {entity: "link/action", params: {linkId: "<link_id>"}}`

If an action has status `failed`, get its messages: `np_list {entity: "link/action", params: {linkId: "<link_id>"}, filters: {id: "<action_id>", include_messages: true}}`

### Required fields (create link)

- `name` (string): link name (convention: `lnk <service-slug>`)
- `service_id` (string UUID): id of the service to link
- `entity_nrn` (string): NRN of the application where it is linked
- `dimensions` (object): link dimensions (must match the service's and the target scopes')
- `specification_id` (string UUID): id of the **link specification** (see "Get the link specification")
- `status` (string, conditional): **CRITICAL**, see "Status and link activation"

### Get the link specification

The API needs a `specification_id` that is a **link specification**, NOT the service specification. To get it:

`np_list {entity: "link_specification", filters: {nrn: "organization=<org_id>:account=<acc_id>"}}`

Match the link specification with the service type (compare the service's `specification_id` with the link_specification's `specification_id`).

**CRITICAL**: besides the id, check `use_default_actions` to decide whether to send `"status": "active"` (see "Status and link activation").

| Service type | Link Specification | `use_default_actions` | `status` in create |
|--------------|-------------------|-----------------------|--------------------|
| SQS Queue | Link SQS Queue | false | `"active"` |
| PostgreSQL (with provisioning) | database-user | **true** | don't send |
| PostgreSQL (without provisioning) | Link PostgreSQL | false | `"active"` |
| Redis | Link Redis | false | `"active"` |
| DynamoDB | Link DynamoDB | false | `"active"` |
| Pubsub Queue | Link Pubsub Queue | false | `"active"` |
| MySQL | MySQL | false | `"active"` |

**IMPORTANT**: ids can vary between organizations. Always read `link_specification` to get the right id and check `use_default_actions`.

### Status and link activation

**CRITICAL**: the `status` field in the create body decides whether the link activates immediately or stays pending provisioning by an external agent. The rule depends on the chosen **link specification**'s `use_default_actions`.

#### Activation rule

| `use_default_actions` | `status` to send | Why |
|-----------------------|------------------|-----|
| `false` (SQS, Redis, DynamoDB, Pubsub, etc.) | `"active"` | No agent processes actions. Without `status: "active"` the link stays `pending` **forever**. |
| `true` (database-user for Postgres, etc.) | **DON'T send** (default `pending`) | A second request, the link action create, is needed for the provisioning action. An external agent runs the action, provisions resources (DB user, password), and moves the link to `active`. |

#### Why it works like this

- `use_default_actions: true` → the link specification has action specifications (CREATE, UPDATE, DELETE). The client creates the action with the link action create, an agent detects it and runs the provisioning.
- `use_default_actions: false` → no action specifications exist. No agent. The only path to `active` is sending it in the create.

#### What happens internally with `status: "active"`

When the service-api receives `status: "active"` in the create body:
1. It sets `selectors.imported = true` automatically (no need to send it)
2. It injects the parameters as environment variables in the scopes immediately
3. It **skips provisioning completely**: a CREATE action cannot be created afterwards

**DANGER**: if `status: "active"` is sent on a link with `use_default_actions: true` (e.g. PostgreSQL), the link is active but **without credentials provisioned** (no username, no password). The link would be incomplete.

#### How to determine `use_default_actions`

In step 5, when getting the link specification, check `use_default_actions`:

```
link_specification.use_default_actions === true  → DON'T send status
link_specification.use_default_actions === false → send "status": "active"
```

#### About `selectors.imported`

There is no need to send `selectors.imported` manually:
- With `"status": "active"` → the service-api sets it to `true` automatically
- Without status (default `pending`) → it stays `false`, the agent handles it

#### Empirical evidence (validated in tests)

| Type | `status` sent | Result | Provisioning |
|------|---------------|--------|--------------|
| SQS (`useDefault: false`) | none | `pending` forever | No agent |
| SQS (`useDefault: false`) | `"active"` | `active` immediately | Not needed |
| PostgreSQL (`useDefault: true`) | none | `pending` → agent → `active` with username/password | Agent provisions |
| PostgreSQL (`useDefault: true`) | `"active"` | `active` but **without username/password** | Skipped |

### Typical body

**Link spec with `use_default_actions: false` (SQS, Redis, DynamoDB, etc.):**

```json
{
  "name": "lnk <name>",
  "service_id": "<service-uuid>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "dimensions": {"environment": "production"},
  "specification_id": "<link-specification-id>",
  "status": "active"
}
```

**Link spec with `use_default_actions: true` (database-user for Postgres, etc.): TWO requests:**

Request 1 (link create):
```json
{
  "name": "lnk <name>",
  "service_id": "<service-uuid>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "dimensions": {"environment": "production"},
  "specification_id": "<link-specification-id>"
}
```

Request 2 (link action create):
```json
{
  "name": "create-<link-slug>",
  "specification_id": "<create_action_spec_id>",
  "parameters": { "permisions": {"read": true, "admin": false, "write": false} }
}
```

Note: do NOT send `status` in request 1. Request 2 creates the action the agent will process.

### Real example (SQS, `use_default_actions: false`)

```json
{
  "name": "lnk scoring-feed",
  "service_id": "00000019-0000-4000-8000-000000000000",
  "entity_nrn": "organization=1:account=2:namespace=3:application=4",
  "dimensions": {"environment": "production"},
  "specification_id": "00000027-0000-4000-8000-000000000000",
  "status": "active"
}
```

### Real example (Postgres DB, `use_default_actions: true`)

Request 1, `np_create {entity: "link"}`:
```json
{
  "name": "lnk orders-db",
  "service_id": "00000006-0000-4000-8000-000000000000",
  "entity_nrn": "organization=1:account=2:namespace=3:application=4",
  "dimensions": {},
  "specification_id": "00000025-0000-4000-8000-000000000000"
}
```

Request 2, `np_create {entity: "link/action", params: {linkId: "<link_id from request 1>"}}`:
```json
{
  "name": "create-lnk-orders-db",
  "specification_id": "00000018-0000-4000-8000-000000000000",
  "parameters": {"permisions": {"read": true, "admin": false, "write": false}}
}
```

**IMPORTANT**: without request 2, the link stays `pending` indefinitely.

### Prior reads

- Application: `np_read {entity: "application", id}`
- Available services: `np_list {entity: "service", filters: {nrn: "<app_nrn>", type: "dependency", limit: 100}}`
- Existing links: `np_list {entity: "link", filters: {nrn: "<app_nrn>"}}`
- Service detail: `np_read {entity: "service", id}`
- Dimensions: `np_list {entity: "dimension", filters: {nrn: "organization=<org>:account=<acc>"}}`

### Response

- `id`: UUID of the created link
- `name`: link name
- `slug`: generated URL-friendly identifier
- `service_id`: UUID of the linked service
- `entity_nrn`: application NRN
- `status`: `pending` → `creating` → `active`
- `dimensions`: link dimensions
- `attributes`: exported parameters (credentials, URLs, etc., generated by the create action)

### Verify

- Link state: `np_read {entity: "link", id: "<link_id>"}`
- If it failed, the link's actions: `np_list {entity: "link/action", params: {linkId: "<link_id>"}}`

### Automatically injected parameters

Creating an active link makes the system inject parameters (environment variables) into the application automatically.

#### Which attributes are exported

The `export` field in the `attributes.schema` of the **service specification** and the **link specification** decides which attributes become parameters:

| `export` value | Behavior |
|---|---|
| `true` | Exported as a `plaintext` parameter, `secret: false` |
| `{"type": "environment_variable", "secret": true}` | Exported as a **secret** parameter |
| `false` or absent | NOT exported |

Example from the SQS Queue service specification:
- `queue_arn`: `export: true` → exported
- `dead_letter_arn`: `export: true` → exported (if it has a value)
- `visibility_timeout`: no `export` → NOT exported

Example from the database-user link specification (Postgres):
- `username`: `export: true` → exported as plaintext
- `password`: `export: {"type": "environment_variable", "secret": true}` → exported as a **secret**
- `permisions`: `export: false` → NOT exported

#### Parameter naming convention

Parameters are named automatically with the convention:

```
<SERVICE_NAME_UPPER_SNAKE>_<ATTRIBUTE_KEY_UPPER>
```

Where:
- `SERVICE_NAME_UPPER_SNAKE`: service name converted to UPPER_SNAKE_CASE (e.g. "test sqs capture" → `TEST_SQS_CAPTURE`)
- `ATTRIBUTE_KEY_UPPER`: attribute key in uppercase (e.g. `queue_arn` → `QUEUE_ARN`)

Examples:
| Service | Attribute | Generated parameter |
|---|---|---|
| "test sqs capture" | `queue_arn` | `TEST_SQS_CAPTURE_QUEUE_ARN` |
| "consulting-prices" | `hostname` | `CONSULTING_PRICES_DB_HOSTNAME` |
| "consulting-prices" | `password` (from the link) | `CONSULTING_PRICES_DB_PASSWORD` |

#### Properties of the injected parameters

- `read_only: true`: cannot be modified manually
- `type: environment`: environment variables
- `encoding: plaintext` or `secret` per the schema's `export`
- The real values are in the parameter's `values[]` array (not in a top-level `value` field)

#### Dimensions and scope

- `dimensions: {}` on the link → parameters are injected **with no dimensional filter** (apply to all scopes)
- `dimensions: {"environment": "production"}` → injected only in scopes matching that dimension

### Notes

- Link specs with `use_default_actions: false`: the link needs `"status": "active"` in the create (one request), it is active immediately
- Link specs with `use_default_actions: true`: TWO requests are needed (link create + link action create). The link is created `pending`, the second request creates the action, an agent processes it, provisions resources, and moves it to `active`
- The link's dimensions decide which scopes the parameters (environment variables) are exported to
- A service can have several links to different applications
- The link name convention is `lnk <service-slug>` but the user can choose another
- If the service has dimensions (e.g. environment=production), the link should have compatible dimensions
- **A service not in the "Available" list cannot be linked** (the service's `linkable_to` must match the application NRN)
- After linking, the new parameters need a re-deploy to be available at runtime

---

## @action Delete a link

Deletes an existing link. There are two methods depending on the link type.

### Method 1: direct DELETE (links without default actions)

For links whose link specification has `use_default_actions: false` (e.g. SQS, Redis):

1. Check the link: `np_read {entity: "link", id: "<link_id>"}`
2. Confirm with the user
3. Execute: `np_delete {entity: "link", id: "<link_id>"}`
4. Verify the deletion

Deletion is immediate (HTTP 200/204, no body).

### Method 2: action-based (links with default actions): RECOMMENDED

For links whose link specification has `use_default_actions: true` (e.g. database-user for Postgres):

> **IMPORTANT**: this is the method the nullplatform UI uses and it is the recommended one because it runs the full deprovisioning (deletes the DB user, revokes permissions, etc.). A forced DELETE is a shortcut that skips deprovisioning.

#### Step 1: Get the delete action specification

1. `np_read {entity: "link", id: "<link_id>"}` and take `specification_id`
2. `np_list {entity: "link_specification/action_specification", params: {linkSpecificationId: "<link_spec_id>"}}`, keep the one with `type: "delete"`

#### Step 2: Confirm with the user

#### Step 3: Execute

`np_create {entity: "link/action", params: {linkId: "<link_id>"}, body: {...}}`:

```json
{
  "name": "delete-<link-slug>",
  "specification_id": "<delete_action_spec_id>",
  "parameters": { <fields of the schema> }
}
```

#### Step 4: Verify

`np_read {entity: "link", id: "<link_id>"}`

The link goes `active` → `deleting` → (deleted).

**IMPORTANT**: deletion via action is **asynchronous**. The link doesn't disappear immediately. Wait for the agent to process the delete action and the link to reach the deleted state.

### Alternative method: force DELETE (not recommended)

For links with `use_default_actions: true`, a direct DELETE can be forced with the query param `force=true`: `np_delete {entity: "link", id, filters: {force: true}}`.

**WARNING**: it deletes the link record but does **NOT run deprovisioning**. Resources (DB user, permissions) are left orphaned. Last resort only.

### Notes

- Links can be deleted in any status (active, pending, failed)
- Deleting a link removes the exported parameters from the affected scopes
- It needs a re-deploy for the changes to reflect at runtime
- **A service cannot be deleted while it has active links or links being deleted**
- Deleting links with default actions is asynchronous: verify all links finished deleting before trying to delete the service
