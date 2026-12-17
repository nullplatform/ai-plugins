# Services

Services are provisioned infrastructure. There are two types:
- **dependency**: databases, caches, load balancers, etc.
- **scope**: internal representation of a scope (only for UUID providers)

Writes below (`np_create` / `np_patch` / `np_delete`) go through only if this connection's token allows them; confirm with the user before each one. Step-by-step flows for them are in
`skills/np-developer-actions` (`np_skill_read {name: "np-developer-actions"}`).

## @endpoint service (read)

Gets details of a service. Tool: `np_read {entity: "service", id}`.

### Parameters
- `id` (path, required): Service UUID

### Response
- `id`: UUID
- `name`: Service name
- `slug`: URL-friendly identifier
- `status`: active | failed | pending | updating | deleting | creating
- `type`: dependency | scope
- `specification_id`: Service specification UUID (template). For type=scope, this is the scope's **provider**
- `desired_specification_id`: If there's a pending update
- `entity_nrn`: Organizational context NRN
- `linkable_to[]`: NRNs of applications that can link this service
- `attributes`: Service-specific configuration
  - Database: host, port, username, database
  - AWS: vpc_id, subnet_ids, access_key_id, secret_access_key
- `selectors`:
  - `category`: database | cache | messaging | any
  - `provider`: aws | gcp | azure | any
  - `sub_category`: more specific
  - `imported`: boolean - whether it's an imported existing resource
- `messages[]`: Events (may be empty - see service actions)

### Navigation
- **→ specification**: `specification_id` → `np_read {entity: "service_specification", id}`
- **→ actions**: `np_list {entity: "service/action", params: {serviceId: "<id>"}}`
- **→ linked apps**: parse `linkable_to[]` NRNs

### Example
`np_read {entity: "service", id: "00000032-0000-4000-8000-000000000000"}`

### Notes
- `status: failed` requires manual intervention
- `messages[]` may be empty even for failed - review the service actions
- `attributes` may contain sensitive credentials
- Imported services (`imported: true`) don't execute provisioning

---

## @endpoint service (list)

Lists services by NRN. Tool: `np_list {entity: "service", filters: {nrn, …}}`.

### Parameters
- `nrn` (query, required): NRN
- `type` (query): Filter by type: `dependency` | `scope`
- `limit`, `offset` (query): Maximum results (default 30)
- also declared by the server: `status`, `status:ne`, `specification_id`, `name`, `entity_nrn`, `sort`, `dimensions`, `include_messages`, `has_links`, `link_entity_nrn`

### NRN with Wildcards
- `organization=123` → Only org-level services
- `organization=123:account=456` → Services of that account
- `organization=123:account=*` → **ALL** org services (wildcard)

### Response
```json
{"paging": {"offset": 0, "limit": 1500}, "results": [...]}
```

### Example
- All services of an organization: `np_list {entity: "service", filters: {nrn: "organization=1:account=*", limit: 1500}}`
- Services of a specific account: `np_list {entity: "service", filters: {nrn: "organization=1:account=2"}}`

### GOTCHA: Do not use application_id as query param
- Listing services with `application_id` **does NOT work** — the API returns HTTP 403 ("Insufficient permissions") but the real error is that this filter is not supported.
- To list services of an application, always use the NRN filter:
  `np_list {entity: "service", filters: {nrn: "organization=<org>:account=<acc>:namespace=<ns>:application=<app>"}}`

### GOTCHA: Visible services vs owned services (owned by app)

The `service` list with an application NRN returns **all visible services** for that application, including services inherited from upper levels (namespace, account, organization). This is the same as what the frontend shows in the "Available" tab.

To get only services **owned by an application** ("Owned by App" tab in the UI):

1. Get all visible services: `np_list {entity: "service", filters: {nrn: "<application nrn>", type: "dependency", limit: 300}}`
2. From the result, keep those whose `entity_nrn` ends with `application=<app_id>`.

The original API had no `entity_nrn` query param and filtered only client-side. This server's
catalog does declare `entity_nrn` as a filter: it may be tried, but check that the result is
narrowed and, if not, filter yourself.

---

## @endpoint service/action (list)

Lists actions executed on a service (GET) or creates a new action (POST). Tool:
`np_list {entity: "service/action", params: {serviceId: "<id>"}, filters: {…}}`.

### Parameters (list)
- `serviceId` (path, required): Service UUID
- `limit`, `offset`, `status`, `name`, `sort` (query)
- `include_messages` (query): includes execution logs; **recommended** when diagnosing

### Response (list)
```json
{
  "results": [
    {
      "id": "uuid",
      "name": "start-blue-green | switch-traffic | finalize-blue-green | create-xxx | update-xxx | delete-xxx",
      "status": "pending | in_progress | success | failed",
      "specification_id": "uuid-of-the-action-specification",
      "parameters": {"deployment_id": "123", "scope_id": "456"},
      "results": {},
      "created_at": "...",
      "updated_at": "..."
    }
  ]
}
```

### Create action (write)

To create an action on a service (e.g., trigger provisioning):
`np_create {entity: "service/action", params: {serviceId: "<id>"}, body: {…}}`

```json
{
  "name": "create-<service-slug>",
  "specification_id": "<action_specification_id>",
  "parameters": { ... }
}
```

- `name`: Convention: `<action_type>-<service_slug>` (e.g., "create-my-queue")
- `specification_id`: Action specification ID (from `np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId}}`)
- `parameters`: Values according to the action specification's `parameters.schema`

Flow in `skills/np-developer-actions`.

### Navigation
- **→ action details**: the same list with `include_messages: true`, action by `id` (or `np_read {entity: "service/action", params: {serviceId, id}}` without messages)
- **← deployment**: filter by `parameters.deployment_id`

### Example
`np_list {entity: "service/action", params: {serviceId: "00000032-0000-4000-8000-000000000000"}, filters: {limit: 200}}`

### Notes
- **This is the endpoint for getting deployment actions** - a deployment has no action list of its own
- For actions of a specific deployment: filter by `parameters.deployment_id`
- Deployment action types: start-blue-green, switch-traffic, finalize-blue-green
- Service provisioning action types: create, update, delete, custom
- Creating a service requires **two requests** when its specification has a `create` action with `managed: false`: first `np_create {entity: "service", body}`, then `np_create {entity: "service/action", …}` with the CREATE action spec. Without the second request, the service stays in `pending` indefinitely. With a managed `create` action, or with none, it is one request (flow in `skills/np-developer-actions`, `docs/services.md` → "Who triggers the create")

---

## @endpoint service/action (read)

Gets details of a specific action. Tool: `np_read {entity: "service/action", params: {serviceId, id: "<action_id>"}}`.

### Parameters
- `serviceId`, `id` (path, required): Service UUID, action UUID
- `include_messages` (query, **recommended**): includes execution logs. `needs CLI`: the OpenAPI
  does not declare it on this read, so `np_read` drops it; use the list above with `include_messages: true` and take the action by `id`.

### Response (with include_messages)
```json
{
  "id": "uuid",
  "name": "finalize-blue-green",
  "status": "failed",
  "parameters": {...},
  "results": {...},
  "messages": [
    {"level": "info", "message": "Executing step: build context", "timestamp": 1765319248732},
    {"level": "info", "message": "Timeout waiting for ingress reconciliation after 120 seconds", "timestamp": 1765319369338}
  ]
}
```

### Notes
- Without `include_messages`, the messages array comes empty
- Action messages show workflow details not visible in deployment messages
- Reveals: internal steps, executed commands, specific errors
- **IMPORTANT**: The `specification_id` field of a service action is an **internal action specification**, NOT a service_specification. Don't confuse with `service.specification_id` which does point to `service_specification`

---

## @endpoint service_specification (list)

Lists available service specifications. Each service specification defines a type of service that can be provisioned (e.g., SQS Queue, Postgres DB, Redis). Tool:
`np_list {entity: "service_specification", filters: {nrn, type, limit}}`.

### Parameters
- `nrn` (query, required): NRN. Use application-level NRN to get specs available in that context.
- `type` (query): `dependency` (infrastructure) | `scope` (scopes)
- `limit`, `offset` (query): Maximum results (default 30)

### Response
```json
{
  "paging": {"offset": 0, "limit": 100},
  "results": [
    {
      "id": "uuid",
      "name": "SQS Queue",
      "slug": "sqs-queue",
      "type": "dependency",
      "selectors": {"category": "Messaging Services", "sub_category": "Message Queue", "provider": "AWS"},
      "schema": {},
      "default_configuration": {},
      "created_at": "...",
      "updated_at": "..."
    }
  ]
}
```

### Example
- Dependency specs for an application: `np_list {entity: "service_specification", filters: {nrn: "organization=<org>:account=<acc>:namespace=<ns>:application=<app>", type: "dependency", limit: 100}}`
- Scope specs for an account: `np_list {entity: "service_specification", filters: {nrn: "organization=<org>:account=<acc>", type: "scope"}}`

### Notes
- `type=dependency`: databases, queues, caches, etc. (used by "+ New service" in the UI)
- `type=scope`: scope/environment types (used by scope creation)
- The `selectors` (category, sub_category, provider) allow classifying and filtering types

---

## @endpoint service_specification (read)

Gets the template/blueprint of a service. Tool: `np_read {entity: "service_specification", id}`.

### Parameters
- `id` (path, required): Specification UUID
- (The frontend also sent `application_id` for context; the OpenAPI does not declare it here and the read works without it.)

### Response
- `id`: UUID
- `name`: Specification name (e.g., "SQS Queue", "Postgres DB")
- `slug`: URL-friendly identifier
- `type`: `dependency` | `scope`
- `selectors`: `{category, sub_category, provider, imported}`
- `attributes`: `{schema, values}` — schema of the service attributes (provisioning output)
- `dimensions`: Dimension restrictions
- `scopes`: Scope restrictions
- `visible_to[]`: NRNs of organizations/accounts that can see this spec
- `assignable_to`: `"any"` or restrictions
- `use_default_actions`: boolean — whether it auto-generates action specs (CREATE, UPDATE, DELETE)
- `created_at`, `updated_at`: timestamps

### Example
`np_read {entity: "service_specification", id: "00000011-0000-4000-8000-000000000000"}`

### Notes
- `attributes.schema` defines the service's **output attributes** (e.g., queue_arn, host, port). Don't confuse with input parameters for creating the service.
- The **input parameters** for creating a service are obtained from the CREATE action specification (`service_specification/action_specification`)
- `use_default_actions: true` indicates that action specs (CREATE, UPDATE, DELETE) were auto-generated when this spec was created
- **`export` field in attributes.schema.properties**: determines which attributes are injected as parameters when linking the service:
  - `"export": true` → exported as plaintext parameter
  - `"export": {"type": "environment_variable", "secret": true}` → exported as secret parameter
  - `"export": false` or absent → NOT exported
  - Example SQS: `queue_arn` (export:true) is exported, `visibility_timeout` (no export) is not

---

## @endpoint service_specification/link_specification (list)

Lists link specifications associated with a service specification. Tool:
`np_list {entity: "service_specification/link_specification", params: {id: "<service_specification_id>"}}`.

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "name": "Link SQS Queue",
      "slug": "link-sqs-queue",
      "specification_id": "uuid-of-service-specification",
      "use_default_actions": false,
      "attributes": {"schema": {}, "values": {}},
      "selectors": {}
    }
  ]
}
```

### Notes
- Useful to know which link specifications are associated with a service type
- The frontend queries this when creating a service to show linking options

---

## @endpoint service_specification/action_specification (list)

Lists action specifications of a service specification (available action templates). Tool:
`np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "<id>"}}`.

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "name": "Upload File",
      "slug": "upload-file",
      "type": "create | update | delete | custom | diagnose",
      "retryable": true,
      "parallelize": false,
      "service_specification_id": "uuid",
      "link_specification_id": null,
      "parameters": {"schema": {...}, "values": {}},
      "results": {"schema": {...}, "values": {}}
    }
  ]
}
```

### Navigation
- **← service_specification**: `np_read {entity: "service_specification", id}`
- **→ action instances**: `np_list {entity: "service/action", params: {serviceId}}` (instances of these specs)

### Example
`np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "00000033-0000-4000-8000-000000000000"}}`

### Notes
- `use_default_actions: true` automatically generates specs of type create, update, delete
- Custom actions are added via `available_actions` in the service-spec.json.tpl
- `parameters` and `results` use `{"schema": {...}, "values": {}}` structure, NOT direct JSON Schema
- `type: custom` = doesn't affect the parent service status (unlike create/update/delete)
- `link_specification_id: null` = service-level action; with value = link-level action

---

## @endpoint link (list)

Lists links (service → application connections) filtered by NRN. Tool:
`np_list {entity: "link", filters: {nrn}}`.

### Parameters
- `nrn` (query, required): application NRN. Use the **application-level** NRN to get only that app's links.
- also declared: `service_id`, `status`, `status:ne`, `include_messages`, `show_descendants`, `limit`, `offset`

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "name": "lnk orders",
      "slug": "lnk-orders",
      "status": "active | pending | creating | failed",
      "service_id": "uuid-of-linked-service",
      "entity_nrn": "organization=...:application=...",
      "dimensions": {"environment": "production"},
      "specification_id": "uuid",
      "attributes": {
        "permisions": {"read": true, "write": true, "admin": false},
        "username": "usr...",
        "password": null
      },
      "selectors": {"category": "...", "imported": false, "provider": "...", "sub_category": "..."}
    }
  ]
}
```

### Navigation
- **→ link detail**: `np_read {entity: "link", id}`
- **→ link actions**: `np_list {entity: "link/action", params: {linkId: "<id>"}}`
- **→ linked service**: `service_id` → `np_read {entity: "service", id}`

### Example
`np_list {entity: "link", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>"}}`

### Notes
- Without an application-level NRN filter, returns links from the entire platform (thousands)
- The `service_id` field allows correlating with the service to know which is linked
- The `attributes` field contains exported parameters (credentials, URLs, etc.)
- Parameters of type `linked_service` in `parameter` are automatically generated by links

---

## @endpoint link (read)

Gets detail of a specific link. Tool: `np_read {entity: "link", id}`.

### Response
- `id`: Link UUID
- `name`: Link name
- `slug`: URL-friendly identifier
- `status`: active | pending | creating | failed
- `service_id`: Linked service UUID
- `entity_nrn`: Application NRN
- `dimensions`: Link dimensions
- `specification_id`: Link specification UUID
- `attributes`: Exported parameters (credentials, URLs, etc.)
- `selectors`: Category, provider, sub_category, imported
- `messages[]`: Link events

### Navigation
- **→ link actions**: `np_list {entity: "link/action", params: {linkId: "<id>"}}`
- **→ service**: `service_id` → `np_read {entity: "service", id}`

### Example
`np_read {entity: "link", id: "00000028-0000-4000-8000-000000000000"}`

### Notes
- If `status: failed`, review the link actions to diagnose
- `attributes` may contain sensitive credentials

---

## @endpoint link/action (list)

Lists actions executed on a link (create, update, delete). Tool:
`np_list {entity: "link/action", params: {linkId: "<id>"}, filters: {…}}`.

### Parameters
- `linkId` (path, required): Link UUID
- `include_messages`, `status`, `name`, `sort`, `limit`, `offset` (query)

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "name": "create-lnk-xxx",
      "slug": "create-lnk-xxx",
      "status": "success | failed | pending | in_progress",
      "link_id": "uuid-of-the-link",
      "parameters": {"permisions": {"read": true, "write": true, "admin": false}},
      "results": {"username": "usr...", "password": null, "permisions": {...}},
      "created_at": "...",
      "updated_at": "..."
    }
  ]
}
```

### Navigation
- **← link**: `np_read {entity: "link", id}`

### Example
`np_list {entity: "link/action", params: {linkId: "00000028-0000-4000-8000-000000000000"}}`

### Create action (write)

To create an action on a link (e.g., provisioning on create, deprovisioning on delete):
`np_create {entity: "link/action", params: {linkId: "<id>"}, body: {…}}`

```json
{
  "name": "delete-<link-slug>",
  "specification_id": "<delete_action_specification_id>",
  "parameters": { ... }
}
```

- `name`: Convention: `<action_type>-<link_slug>` (e.g., "delete-lnk-prices-prod")
- `specification_id`: Delete action specification ID (from `np_list {entity: "link_specification/action_specification", params: {linkSpecificationId}}`)
- `parameters`: Values according to the delete action specification's `parameters.schema`

**NOTE**: This is the method the UI uses to delete links with `use_default_actions: true`.
Creates a delete action that an agent processes to deprovision resources (delete DB user, etc.).

### Notes
- This is where the actual link provisioning errors are
- The `parameters` field shows what was sent, `results` shows what was generated (e.g., credentials)
- For detailed messages of a failed action: the same list with `include_messages: true`
- To **delete** links with `use_default_actions: true`: create a delete action (above). This executes deprovisioning (flow in `skills/np-developer-actions`, service links).
- Deletion via action is asynchronous — the link goes through `deleting` status before disappearing

---

## Link and its actions nested under application and service (no tool)

Alternative endpoints nested under application/service for a link and its actions.
`needs CLI: reading a link or its actions nested under its application and service` — no tool
does it. Use `np_read {entity: "link", id}` and
`np_list {entity: "link/action", params: {linkId}}` instead, which return the link and its actions.

Response of the nested link: `id`, `service_id`, `application_id`, `status`, `parameters`
(variables exported to the app). Actual linking errors are in the actions.

---

## @endpoint link_specification (list)

Lists available link specifications. Each link specification defines the template for creating a link of a specific service type. Tool:
`np_list {entity: "link_specification", filters: {nrn}}`.

### Parameters
- `nrn` (query, required): NRN (at account level)
- `limit`, `offset` (query)

### Response
```json
{
  "paging": {"offset": 0, "limit": 30},
  "results": [
    {
      "id": "uuid",
      "name": "Link SQS Queue",
      "slug": "link-sqs-queue",
      "specification_id": "uuid-of-service-specification",
      "use_default_actions": false,
      "attributes": {"schema": {}, "values": {}},
      "selectors": {}
    }
  ]
}
```

### Relationship with service_specification

The link_specification's `specification_id` field points to the corresponding `service_specification`.
This allows matching: given a service with `specification_id = X`, search for the link_specification whose `specification_id` is also `X`.

### Known link specifications

The last column is what these stock link specifications need as shipped. An organization can add or remove action specifications on any of them, so read `link_specification/action_specification` before deciding.

| Name | ID | Service Spec ID | use_default_actions | status in create (typical) |
| --- | --- | --- | --- | --- |
| Link SQS Queue | `00000027-0000-4000-8000-000000000000` | `00000011-...` (SQS Queue) | false | `"active"` |
| Link PostgreSQL | `00000012-0000-4000-8000-000000000000` | `00000016-...` | false | `"active"` |
| database-user | `00000025-0000-4000-8000-000000000000` | `00000001-...` (Postgres) | **true** | don't send |
| Link Redis | `00000015-0000-4000-8000-000000000000` | `00000009-...` | false | `"active"` |
| Link DynamoDB | `00000017-0000-4000-8000-000000000000` | `00000014-...` | false | `"active"` |
| Link Pubsub Queue | `00000007-0000-4000-8000-000000000000` | `00000029-...` | false | `"active"` |
| Link SQS Agent | `00000034-0000-4000-8000-000000000000` | `00000003-...` | false | `"active"` |
| MySQL | `00000005-0000-4000-8000-000000000000` | `00000030-...` | false | `"active"` |
| Serverless Valkey Link | `00000020-0000-4000-8000-000000000000` | `00000010-...` | false | `"active"` |
| Read Access | `00000022-0000-4000-8000-000000000000` | `00000023-...` | **true** | don't send |
| Link cache | `00000026-0000-4000-8000-000000000000` | `00000023-...` | **true** | don't send |

### Example
`np_list {entity: "link_specification", filters: {nrn: "organization=1:account=2"}}`

### Notes
- IDs may vary between organizations. Always query this endpoint to get the correct ID.
- **`use_default_actions: true`**: when creating the link specification, action specifications are generated (CREATE, UPDATE, DELETE), listed with `link_specification/action_specification`.
- **`use_default_actions: false`**: none are generated. The link specification has only the action specifications someone wrote for it, which can be none.
- **How to create a link is decided by the `create` action that actually exists**, not by this flag (`np_create {entity: "link", body}`; flow in `skills/np-developer-actions`, `docs/service-links.md` → "Status and link activation"):
  - a `create` action with `managed: false`: the client creates it with `np_create {entity: "link/action", …}`, an agent processes it and provisions resources (e.g., create DB user, generate password), transitioning the link to `active`
  - a `create` action with `managed: true`: the platform creates it when the link is created
  - no `create` action: the link must be created with `"status": "active"`. Without it, the link stays in `pending` forever

---

## @endpoint link_specification/action_specification (list)

Lists action specifications of a link specification. Only exist for link specifications with `use_default_actions: true`. Tool:
`np_list {entity: "link_specification/action_specification", params: {linkSpecificationId: "<id>"}}`.

### Response
```json
{
  "results": [
    {
      "id": "uuid",
      "name": "create database-user",
      "slug": "create-database-user",
      "type": "create | update | delete",
      "link_specification_id": "uuid",
      "parameters": {"schema": {...}, "values": {}},
      "results": {"schema": {...}, "values": {}}
    }
  ]
}
```

### Key fields
- `type`: `create` (for provisioning on link), `update` (for modifying), `delete` (for deleting)
- `parameters.schema`: JSON Schema of input parameters (e.g., read/write/admin permissions)
- `results.schema`: JSON Schema of results (e.g., generated username, password)
- `parameters.schema.properties[].target`: which link `attribute` the result maps to

### Example
`np_list {entity: "link_specification/action_specification", params: {linkSpecificationId: "00000025-0000-4000-8000-000000000000"}}`

### Notes
- A link specification has the action specifications that were generated for it (`use_default_actions: true`) or written for it by hand: the list can be empty or not under either value of the flag
- The `create` type is needed for the second request when creating a link (`np_create {entity: "link/action", …}`)
- Structure identical to `service_specification/action_specification`

---

## Services of type=scope

Each scope with UUID provider has an associated service of `type=scope`. This service:
- Contains the **scope's capabilities** in the `attributes` field
- Its `specification_id` is the scope's **provider**
- Its `entity_nrn` contains the scope's complete NRN

### Scope ↔ Service Relationship

```
Scope (UUID provider)
  └── instance_id → Service (type=scope)
                      ├── specification_id = provider UUID
                      ├── attributes = scope capabilities
                      └── entity_nrn = scope NRN
```

### Usage: List scopes by provider

1. `np_list {entity: "service", filters: {nrn: "organization={org_id}:account=*", type: "scope", limit: 1500}}`
2. Keep those whose `specification_id` = the provider UUID (or pass `specification_id` in `filters`).

### Usage: Compare capabilities between scopes

Find scopes that don't have a certain capability: from the services of one `specification_id`,
keep those whose `attributes` lacks the key (e.g. `traffic_management`), and report `name` and the
`scope_id` (from `entity_nrn`, after `scope=`).

### Notes
- Only scopes with UUID provider have an associated service
- Scopes with legacy provider (`AWS:SERVERLESS:LAMBDA`, etc.) do NOT have a type=scope service
- The service's `attributes` field is equivalent to the scope's `capabilities`
