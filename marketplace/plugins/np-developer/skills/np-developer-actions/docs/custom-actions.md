# Custom Actions

Run custom actions defined in a service specification or link specification.

**Custom actions** let developers operate infrastructure components in an audited way, with approvals, limited to the specific commands the platform team defined.

## Action specification types

| Type | Purpose | Visible in "Run action" | Who runs it |
|------|---------|------------------------|-------------|
| `create` | Provision the resource on creation | No | Client when creating a service/link |
| `update` | Update the resource configuration | No | Client when updating |
| `delete` | Destroy the resource on deletion | No | Client when deleting |
| `custom` | Ad-hoc operations defined by the platform team | **Yes** | Developer on demand |

Only `custom` ones appear in the frontend "Run action" dropdown; those are what the developer can run any time.

## Where custom actions can exist

- **Service level**: defined in the `service_specification`. Run with `np_create {entity: "service/action", params: {serviceId}}`. Example: "Run DML Query", "Run DDL Query" on a Postgres DB.
- **Link level**: defined in the `link_specification`. Run with `np_create {entity: "link/action", params: {linkId}}`. Only available if the link specification has custom action specs.

Writes go through only if this connection's token allows them. Confirm with the user first.

---

## @action Run a custom action on a service

Runs a custom action on a service.

### Mandatory flow

> Discovery (steps 0-3) uses `np_lake_query` / `np_read` / `np_list`. The write (step 6) uses `np_create`.

#### Step 0: Find the service by name (lake)

If the user says "run a query on my postgres" or gives a name instead of an id:

```sql
SELECT s.id, s.name, s.status, ss.name AS spec_name
FROM services_services AS s FINAL
JOIN services_service_specifications AS ss FINAL ON s.specification_id = ss.id
WHERE s._deleted = 0 AND s.deleted_at IS NULL
AND (s.name ILIKE {term:String} OR ss.name ILIKE {term:String})
LIMIT 10
```

Run with `np_lake_query {sql, params: {term: "%postgres%"}}`. If the lake is unavailable, the user must give the service_id.

#### Step 1: Service data

`np_read {entity: "service", id: "<service_id>"}`

From the response take `specification_id` (the service specification id).

#### Step 2: List available action specifications

`np_list {entity: "service_specification/action_specification", params: {serviceSpecificationId: "<spec_id>"}}`

Keep those with `type: "custom"`: these are what the developer can run.

Show the user the available actions:

| # | Name | Slug | Required parameters |
|---|------|------|---------------------|

Where:
- **Name**: `name` of the action specification
- **Slug**: `slug` (used as `name` in the create)
- **Required parameters**: `required` fields of `parameters.schema`

If only one custom action exists and the user already said which, skip to step 4.

#### Step 3: Ask which action to run

Ask the user, listing the custom actions (max 4 options).

#### Step 4: Action parameters

From the chosen action specification's `parameters.schema`, take:
- **Required fields** (`required[]`): the user must fill them
- **Optional fields**: show with their defaults
- **Type of each field**: string, boolean, number, object, array, enum

Present the fields and ask for values. If there is a `uiSchema`, use it as a presentation guide (e.g. `"multi": true` means a textarea).

#### Step 5: Confirm with the user

Show:
- **WHAT**: `np_create {entity: "service/action", params: {serviceId}}` with the full body
- **WHY**: "To run action X on service Y with parameters Z"

Ask for explicit confirmation.

#### Step 6: Execute

`np_create {entity: "service/action", params: {serviceId: "<service_id>"}, body}`:

```json
{
  "name": "<action_slug>",
  "specification_id": "<action_spec_id>",
  "parameters": { <parameter values> }
}
```

Body fields:
- `name` (string, required): slug of the action specification (e.g. "run-dml-query")
- `specification_id` (uuid, required): id of the `custom` action specification
- `parameters` (object, required): values for the `parameters.schema` fields

#### Step 7: Verify

The action goes `pending` → `in_progress` → `success` or `failed`.

Poll (wait ~15 seconds between attempts):
`np_read {entity: "service/action", params: {serviceId: "<service_id>", id: "<action_id>"}}`

If `status: "success"`:
- Show `results` to the user (the output values defined in `results.schema`)

If `status: "failed"`:
- Read it again with messages to diagnose. `np_read` takes no query params, so list instead:
  `np_list {entity: "service/action", params: {serviceId: "<service_id>"}, filters: {id: "<action_id>", include_messages: true}}`
- The messages hold the agent's logs (line by line of the script it ran)
- Look for lines with `error:` to find the cause

### Typical body

```json
{
  "name": "<action-slug>",
  "specification_id": "<action-spec-uuid>",
  "parameters": {
    "field1": "value1",
    "field2": true
  }
}
```

### Response

- `id`: UUID of the created action
- `status`: `pending` → `in_progress` → `success` | `failed`
- `parameters`: the parameters sent
- `results`: output values (defined by the action spec `results.schema`)
- `created_by`: id of the user who created it
- `created_at` / `updated_at`: timestamps

### Notes

- Custom actions do NOT affect the parent service/link status (unlike create/update/delete)
- The create `name` is the action spec `slug`, not a free name
- `parameters` must satisfy the action spec `parameters.schema`
- `results` follow the action spec `results.schema`
- The agent runs a specific script per action (e.g. `postgres-db/service/run-dml-query`)
- The agent may create ephemeral pods in K8s to run the action (ConfigMap + Secret + Pod)
- Execution time varies by action (typically 10-30 seconds)
- Custom actions are auditable: who ran them and when is recorded

---

## @action Run a custom action on a link

Runs a custom action on a link.

### Mandatory flow

Identical to the service flow but:

1. Take the link's `specification_id` (link specification id): `np_read {entity: "link", id: "<link_id>"}`
2. Read the link specification's action specifications:
   `np_list {entity: "link_specification/action_specification", params: {linkSpecificationId: "<link_spec_id>"}}`
3. Keep those with `type: "custom"`
4. Run against the link:
   `np_create {entity: "link/action", params: {linkId: "<link_id>"}, body: {"name": "<action_slug>", "specification_id": "<action_spec_id>", "parameters": {...}}}`
5. Verify: `np_read {entity: "link/action", params: {linkId, id: "<action_id>"}}`; for messages, `np_list {entity: "link/action", params: {linkId}, filters: {id: "<action_id>", include_messages: true}}`

### Notes

- Not every link specification has custom actions
- If there are none, the link's "Run action" button is disabled in the UI

---

### History of executed actions (lake)

Previous actions on a service or link:

```sql
SELECT id, name, slug, status, created_at
FROM services_actions FINAL
WHERE _deleted = 0 AND deleted_at IS NULL
AND service_id = {service_uuid:String}
ORDER BY created_at DESC LIMIT 10
```

For a link, replace `service_id` with `link_id = {link_uuid:String}`.
