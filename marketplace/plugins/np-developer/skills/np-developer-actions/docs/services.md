# Services (Provisioning)

Write actions to provision new infrastructure services (databases, queues, caches, etc.).

Writes (`np_create`, `np_patch`, `np_delete`) go through only if this connection's token allows them. Confirm with the user first.

## @action Create a service

Creates a new infrastructure service in an application.

### Mandatory creation flow

**IMPORTANT**: creating a service needs prior discovery to identify the available service types and their configuration schemas. Do NOT assume service specification ids or schemas.

> Discovery (steps 0-4) uses `np_lake_query` / `np_list` / `np_read`. The write (step 7) uses `np_create`.

> **Tip:** the discovery steps are **independent** queries (service specifications, action specs, dimensions): issue them **in parallel**.

#### Step 0: Find existing services by name (lake)

Before creating, check whether a similar service exists (avoid duplicates):

```sql
SELECT s.id, s.name, s.slug, s.status, s.type,
       ss.name AS spec_name
FROM services_services AS s FINAL
JOIN services_service_specifications AS ss FINAL ON s.specification_id = ss.id
WHERE s._deleted = 0 AND s.deleted_at IS NULL
AND s.entity_nrn LIKE {app_pattern:String}
ORDER BY s.name
LIMIT 20
```

with `params: {app_pattern: "%application=<app_id>%"}`. Filter by name or type: `AND (s.name ILIKE {term:String} OR ss.name ILIKE {term:String})`.

If the lake is unavailable, continue with step 1.

#### Step 1: Application data

`np_read {entity: "application", id: "<app_id>"}`

From the NRN take `organization_id`, `account_id`, `namespace_id`. The application's full NRN is used as the service's `entity_nrn`.

#### Step 2: List available service specifications

Service types are NOT fixed. Each organization/account can have different types. Discover them by reading service_specifications filtered by the application-level NRN and `type=dependency`:

`np_list {entity: "service_specification", filters: {nrn: "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>", type: "dependency", limit: 100}}`

> **Lake**: find a service specification by name:
> ```sql
> SELECT id, name, slug, type
> FROM services_service_specifications FINAL
> WHERE _deleted = 0 AND deleted_at IS NULL
> AND name ILIKE {term:String}
> LIMIT 20
> ```
> Note: the lake has specs but NOT the `action_specification` with parameter schemas. Step 4 (get the action schema) stays with `np_list`.

**NOTE**: the `type=dependency` filter excludes `scope`-type specifications (those create scopes, not infrastructure services). The application-level NRN is what the frontend uses.

Show the user the available service specifications with:

| # | Name | Category | Sub-category | Provider |
|---|------|----------|--------------|----------|

Where:
- **Name**: the service specification's `name` (e.g. "SQS Queue", "Postgres DB", "Redis")
- **Category**: `selectors.category` (e.g. "Database", "Messaging Services")
- **Sub-category**: `selectors.sub_category` (e.g. "Relational Database", "Message Queue", "In-memory Cache")
- **Provider**: `selectors.provider` (e.g. "AWS", "GCP", "K8S")

If the user asked for something specific (e.g. "create a database"), filter the list by name or category.

#### Step 3: Ask which service type to create

Ask the user, showing the prioritized service specifications (max 4 options per question). If more than 4, group by category or show the most relevant first.

#### Step 4: Configuration schema and dimensions

Three parallel reads:

- Service specification detail (attributes schema, dimensions, etc.): `np_read {entity: "service_specification", id: "<spec_id>"}` (the API also accepts `application_id` as a query param on this read; `np_read` cannot pass it)
- Action specifications (to get the CREATE action's schema → the form fields): `np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "<spec_id>"}}`
- Available dimensions: `np_list {entity: "dimension", filters: {nrn: "organization=<org_id>:account=<acc_id>"}}`

**From the action specifications**, look for the one with `type: "create"` and note its `managed` flag. Whether it exists, and who triggers it, decides the whole flow: see "Who triggers the create" below. Do not assume it exists.

When it exists, its `parameters.schema` defines the **input parameters** for creating the service. These are the fields the user must fill (equals the UI form). When the specification has no `create` action, the fields come from the service specification's `attributes.schema` instead.

Example for SQS Queue, the `Create SQS Queue` action spec has:

```json
{
  "parameters": {
    "schema": {
      "type": "object",
      "properties": {
        "fifo": {"type": "boolean", "default": false},
        "dead_letter": {"type": "boolean", "default": false}
      }
    }
  }
}
```

#### How to read an action spec `parameters.schema`

The CREATE action spec's `parameters.schema` is a standard JSON Schema defining the **inputs** the client must build. It is the source of truth that maps to questions for the user and finally to the body of the service action create. Fields vary by provider: each service specification has its own schema, and the SQS example above is only illustrative.

Reading guide:

| In the schema... | Translates to... |
| --- | --- |
| `required: ["X", "Y"]` | Fields `X` and `Y` are mandatory questions (unless they have a `default`) |
| `properties.X.default: <v>` | Can be omitted: if not sent, the backend uses `<v>` |
| `properties.X.enum: [a, b, c]` | Valid options: present as a question with those three options |
| `properties.X.oneOf: [{const: a, title: "T"}, ...]` | Same as enum, but with a friendly title for the UI |
| `properties.X.anyOf: [{const: ...}, {type: "number", minimum: ...}]` | Enum with free fallback: predefined options or any value meeting the subschema |
| `properties.X.description` | Useful text for the prompt to the user |
| `properties.X.type: "object"` with `properties.X.properties` | Nested object: repeat the same analysis one level in |

**Practical rule:** copy the key names **verbatim** from the schema. Don't normalize, don't fix spelling, don't pluralize. If the schema declares a misspelled property (e.g. `permisions` instead of `permissions`), it must be sent exactly like that; otherwise the backend silently ignores it and uses defaults, producing a provisioning that "passes" but with the wrong configuration.

This pattern applies to service CREATE action specs and to link CREATE action specs (see `service-links.md`).

The action spec's `results.schema` defines what the agent returns after provisioning (e.g. `queue_arn`, `dead_letter_arn`). These map to the service's `attributes` through the `target` field.

**From the service specification**, take:
- `attributes.schema`: schema of the service attributes. With a `create` action they are its output; with none they are the input you send
- `dimensions`: the service's dimension restrictions
- `use_managed_actions`: whether the platform triggers this specification's managed actions itself
- `use_default_actions`: whether its action specs were auto-generated. It does **not** tell you whether a `create` action exists: a specification can have hand-written actions with `use_default_actions: false`, or none at all. Read the action specifications

#### Who triggers the create

One read decides the flow: the `create` action in the specification's action specifications (step 4).

| The specification has… | Who triggers the action | What you send | Status right after |
| --- | --- | --- | --- |
| a `create` action with `managed: false` | you | **two requests**: the service with no `status` and no `attributes`, then the action with its `parameters` | `pending`, until the action is created |
| a `create` action with `managed: true` | the platform | **one request**: the service with its `attributes`. Do not create the action | `creating` |
| no `create` action | nobody: there is nothing to run | **one request**: the service with its `attributes` and `"status": "active"` | `active` |

The platform triggers an action only when both hold: the specification has `use_managed_actions: true` and the action has `managed: true`. Any other `create` action is yours to trigger.

Three ways this goes wrong, each leaving a service that looks created and is not usable:

- **Two requests, only the first sent**: the service stays `pending` indefinitely. Nothing retries the missing action.
- **No `create` action and no `"status": "active"`**: the service is created `pending` and nothing will ever move it, because there is no action to run. See "A service stuck in `pending`" below.
- **`"status": "active"` on a specification that has a `create` action**: the service is recorded as imported (`selectors.imported: true`), nothing is provisioned, and the `create` action can no longer run (it only runs on a `pending` service). Send it only when the user is registering a resource that already exists.

The same reading applies to links, with the link specification's own action specifications (see `service-links.md`).

#### Step 5: Ask name, dimensions and configuration

Ask the user:

1. **Service name**: ask for a descriptive name
2. **Dimensions**: propose dimensions based on the available ones (e.g. environment=production)
3. **Configuration parameters**: present the fields of the CREATE action spec's `parameters.schema` with their defaults. With no `create` action, present the fields of the service specification's `attributes.schema`

#### Step 6: Confirm with the user

Show the full bodies to send, according to "Who triggers the create":
- **WHAT**, with a `create` action you trigger: `np_create {entity: "service"}` + `np_create {entity: "service/action"}` (TWO requests)
- **WHAT**, with a managed `create` action or with none: `np_create {entity: "service"}` (ONE request; with none, it includes `"status": "active"`)
- **WHY**: "To create a service of type X in application Y with dimensions Z"

Ask for explicit confirmation.

#### Step 7: Execute

Follow the row of "Who triggers the create" that matches the specification.

##### A `create` action you trigger (`managed: false`): two sequential requests

**Request 1: create the service**: `np_create {entity: "service", body: {...}}`

```json
{
  "name": "<service_name>",
  "specification_id": "<service_specification_id>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "linkable_to": ["organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>"],
  "dimensions": {},
  "selectors": {"imported": false}
}
```

Body fields:
- `name` (string, required): descriptive service name
- `specification_id` (uuid, required): id of the service specification chosen in step 3
- `entity_nrn` (string, required): NRN of the owner application (from step 1)
- `linkable_to` (array of NRN, required): NRNs it can be linked from. By default, only the application itself
- `dimensions` (object): service dimensions. `{}` = "Any" (no restriction). E.g. `{"environment": "production"}`
- `selectors.imported` (boolean): `false` = service owned by the app

**NOTE**: the frontend also sends `"entity": "service"` but it is not needed. On this path don't send `status` (the backend sets it to `pending`) and don't send `attributes` (they arrive with the action).

**Request 2: create the provisioning action**

From request 1's response take the created service's `id`. Then: `np_create {entity: "service/action", params: {serviceId: "<service_id>"}, body: {...}}`

```json
{
  "name": "create-<service_slug>",
  "specification_id": "<create_action_spec_id>",
  "parameters": { <fields of the CREATE action spec schema> }
}
```

Body fields:
- `name` (string, required): `"create-<slug>"` where slug is the service name in kebab-case
- `specification_id` (uuid, required): id of the `create` action specification (from step 4)
- `parameters` (object, required): values of the CREATE action spec's `parameters.schema` fields

Full example for SQS Queue:

Request 1, `np_create {entity: "service"}`:
```json
{
  "name": "my-events-queue",
  "specification_id": "00000011-0000-4000-8000-000000000000",
  "entity_nrn": "organization=1:account=2:namespace=3:application=4",
  "linkable_to": ["organization=1:account=2:namespace=3:application=4"],
  "dimensions": {},
  "selectors": {"imported": false}
}
```

Request 2, `np_create {entity: "service/action", params: {serviceId: "<service_id from request 1>"}}`:
```json
{
  "name": "create-my-events-queue",
  "specification_id": "00000004-0000-4000-8000-000000000000",
  "parameters": {"fifo": false, "dead_letter": true}
}
```

**IMPORTANT**: without request 2, the service stays `pending` indefinitely. The external agent watches actions in `pending`/`in_progress` and processes them.

##### A managed `create` action (`managed: true`): one request

`np_create {entity: "service", body: {...}}` with the same body as request 1 above, plus `attributes`: the values the `create` action's `parameters.schema` asks for. The platform creates the action itself and answers with the service in `creating`. Do not send `status` and do not create the action: a second `create` action is refused while the first is in flight.

##### No `create` action: one request

`np_create {entity: "service", body: {...}}`:

```json
{
  "name": "<service_name>",
  "specification_id": "<service_specification_id>",
  "entity_nrn": "organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>",
  "linkable_to": ["organization=<org_id>:account=<acc_id>:namespace=<ns_id>:application=<app_id>"],
  "dimensions": {},
  "attributes": { <fields of the service specification's attributes.schema> },
  "status": "active"
}
```

- `attributes` (object): the values of the service specification's `attributes.schema`. Its `required` fields are enforced on this request
- `status` (string): `"active"`. There is no action to move the service out of `pending`, so the create itself must say it

The answer comes back `active`. There is no second request.

#### Step 8: Verify after creation

`np_read {entity: "service", id: "<service_id>"}`

With a `create` action the service goes `pending` → `creating` → `active` (it starts at `creating` when the action is managed). With none it is `active` from the create.

If the status is not `active` after a few minutes, review the service's actions to diagnose: `np_list {entity: "service/action", params: {serviceId: "<service_id>"}}`

If the action is `failed`, check the `results` field for the error message. If the service is `pending` and the list is empty, the action was never created: see below.

#### A service stuck in `pending`

A service that is `pending` with no actions is missing the step that would have moved it. Read its specification's action specifications (step 4) and finish the flow:

- **The specification has a `create` action with `managed: false`**: create it now, as in request 2 above. A `create` action is accepted while the service is `pending`.
- **The specification has no `create` action**: `np_patch {entity: "service", id: "<service_id>", body: {"status": "active"}}`. Nothing else will move it.

A link cannot be created on a service until the service is `active`.

### Known service specifications (reference)

| Name | ID | Category | Sub-category | Provider |
|------|----|----------|--------------|----------|
| SQS Queue | `00000011-0000-4000-8000-000000000000` | Messaging Services | Message Queue | AWS |
| SQS Agent | `00000003-0000-4000-8000-000000000000` | Messaging Services | Message Queue | AWS |
| Pubsub | `00000029-0000-4000-8000-000000000000` | Messaging Services | Message Queue | GCP |
| Postgres DB | `00000001-0000-4000-8000-000000000000` | Database | Relational Database | K8S |
| PostgreSQL | `00000016-0000-4000-8000-000000000000` | Database | Relational Database | AWS |
| MySQL | `00000030-0000-4000-8000-000000000000` | Database | Relational Database | AWS |
| Redis | `00000009-0000-4000-8000-000000000000` | Database | In-memory Cache | AWS |
| Serverless Valkey | `00000010-0000-4000-8000-000000000000` | Database | In-memory Cache | AWS |
| DynamoDB | `00000014-0000-4000-8000-000000000000` | Database | NoSQL Database | AWS |

**IMPORTANT**: ids can vary between organizations. Always read `service_specification` to get the right ids.

### Notes

- With a `create` action the service is created `pending` (or `creating`, when the action is managed) and reaches `active` when the agent provisions it. With no `create` action it is `active` only because the create sent `"status": "active"`
- The service's `entity_nrn` decides which application it belongs to (owned)
- After creating the service, you normally need to **link** it to the application (see `service-links.md`)
- The `"entity": "service"` field the frontend sends in the service create is NOT required by the API
- Attributes with `"export": true` in the service specification's `attributes.schema` become parameters on linking (see `service-links.md`, section "Automatically injected parameters")

---

## @action Delete a service

Deletes an existing service and destroys its provisioned resources.

### Mandatory deletion flow

**IMPORTANT**: how a service is deleted depends on the `delete` action of its specification, read the same way as the `create` one:

| The specification has… | How to delete |
| --- | --- |
| a `delete` action with `managed: false` | Create that action (steps below). A direct `np_delete {entity: "service", id}` is refused with a 400 that says to use the `delete` action |
| a `delete` action with `managed: true` | `np_delete {entity: "service", id: "<service_id>"}`. The platform creates the action and answers with the service in `deleting` |
| no `delete` action | `np_delete {entity: "service", id: "<service_id>"}` removes it directly |

> **IMPORTANT**: before deleting a service, check it has **no links**, archived ones included. Delete the links first (see `service-links.md`) and then the service.

A `delete` action runs on a service that is `active`, `failed`, `cancelled` or `archived`. A `failed` service is deleted the same way as an active one.

#### A service that was never provisioned

A service still `pending` (its `create` action was never created, or never ran) cannot run the `delete` action. Either finish the create (see "A service stuck in `pending`"), or remove the record with `np_delete {entity: "service", id: "<service_id>", filters: {force: true}}`.

**WARNING**: `force` removes the service without running any action. Use it only when nothing was provisioned; on a provisioned service it leaves the resources orphaned.

#### Step 1: Service and its delete action specification

- Service detail: `np_read {entity: "service", id: "<service_id>"}`
- Action specifications (look for `type: "delete"`): `np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "<spec_id>"}}`

From the action specifications look for the `type: "delete"` one and take its `id`, its `managed` flag and its `parameters.schema`. The steps below are for a `delete` action with `managed: false`; for the other two cases use the table above.

#### Step 2: Confirm with the user

Show:
- **WHAT**: `np_create {entity: "service/action", params: {serviceId}}` with the delete action body
- **WHY**: "To delete service X and destroy its resources"

#### Step 3: Execute

`np_create {entity: "service/action", params: {serviceId: "<service_id>"}, body: {...}}`:

```json
{
  "name": "delete-<service-slug>",
  "specification_id": "<delete_action_spec_id>",
  "parameters": { <fields of the delete action spec schema> }
}
```

#### Step 4: Verify

`np_read {entity: "service", id: "<service_id>"}`

The service goes `active` → `deleting` → (deleted: the API returns an error or an object with no data).

### Notes

- The agent destroys the resources (infra, pods, etc.) and then marks the service as deleted
- The delete action's `parameters` come from the delete action spec's `parameters.schema` (they can be the same as create's)
- If the delete action fails, read it with messages: `np_list {entity: "service/action", params: {serviceId}, filters: {id: "<action_id>", include_messages: true}}`

---

## @action Change a service specification

Changes an existing service specification. Allows changing `visible_to` to control which organizations/accounts can see the spec.

### Main use case: hide/show service specifications

To hide a spec (so it doesn't show in the UI's "New Service"): `np_patch {entity: "service_specification", id: "<spec_id>", body: {"visible_to": []}}`

To restore visibility: `np_patch {entity: "service_specification", id: "<spec_id>", body: {"visible_to": ["organization=<org_id>:account=<acc_id>"]}}`

### Response

Returns the full service specification object with the updated fields.

### Notes

- **Only works for specs of your organization**. Specs shared with other organizations (e.g. `visible_to: ["organization=1", "organization=2"]`) return **403 Forbidden** if you try to change them from an org that is not the owner.
- Needs elevated permissions on the API key (service_specification:write grants or similar).
- `np_update` on a service specification **does not exist** (returns 404): use `np_patch`.
- Setting `visible_to: []` hides the spec from the UI's "New Service" but doesn't affect services already created with that spec.

---

## @action Change a template

Changes an application template. Allows renaming templates and changing other fields.

### Example: rename a template

`np_patch {entity: "template", id: "<template_id>", body: {"name": "Acme - Frontend Starter Kit"}}`

### Response

Returns the full template object with the updated fields.

### Notes

- Needs elevated permissions on the API key.
- `np_update` on a template **does not exist** (returns 404): use `np_patch`.
- To find the template_id: `np_list {entity: "template", filters: {limit: 200, target_nrn: "<nrn>", global_templates: true}}` and search by name or repository URL.

---

### History of actions on a service (lake)

Actions run on a service (provisioning, updates, custom actions):

```sql
SELECT id, name, slug, status, created_at
FROM services_actions FINAL
WHERE _deleted = 0 AND deleted_at IS NULL
AND service_id = {service_uuid:String}
ORDER BY created_at DESC LIMIT 10
```

`audit_events` has no `_deleted` and needs no `FINAL` (append-only table).
