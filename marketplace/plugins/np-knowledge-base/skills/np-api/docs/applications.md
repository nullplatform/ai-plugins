# Applications

Applications are deployable code containers that define runtime, build, health checks, and resources.

## @endpoint application (read)

Gets details of an application. Tool: `np_read {entity: "application", id}`.

### Parameters
- `id` (path, required): Application ID

### Response
- `id`: Numeric ID
- `name`: Unique name within the namespace
- `type`: service | function | job | static
- `status`: active | inactive | archived
- `nrn`: Hierarchical identifier (organization=X:account=Y:namespace=Z:application=W)
- `specification.runtime`: language, version
- `specification.build`: command, output_path
- `specification.health_check`: path, port, initial_delay_seconds, period_seconds, timeout_seconds, failure_threshold
- `specification.resources`: memory, cpu
- `metadata`: Additional properties (only in individual read, NOT in lists)

### Navigation
- **→ namespace**: extract namespace_id from NRN → `np_read {entity: "namespace", id}`
- **→ scopes**: `np_list {entity: "scope", filters: {application_id: "<id>"}}`
- **→ builds**: `np_list {entity: "build", filters: {application_id: "<id>"}}`
- **→ services**: via `linkable_to` in services

### Example
`np_read {entity: "application", id: "4"}`

### Notes
- `specification.health_check` is critical for deployment troubleshooting
- `initial_delay_seconds` too low causes probe failures in Java apps (need 60-120s)
- `metadata` only available in individual read, NOT in lists - cannot filter by metadata

---

## @endpoint application (list)

Lists applications. Tool: `np_list {entity: "application", filters: {…}}`.

### Parameters
- `namespace_id` (query): Filter by namespace
- `limit`, `offset` (query): Pagination (default limit 30)
- `status` (query): active, inactive, archived. Not declared by the server's catalog for this
  operation, so it is ignored and reported back: from the result, keep `status: active` yourself.

### Response
```json
{"paging": {"total": 69, "offset": 0, "limit": 30},
 "results": [{"id": 123, "name": "my-app", "type": "service", "status": "active"}]}
```

### Navigation
- **→ application details**: `np_read {entity: "application", id}` for each result

### Example
`np_list {entity: "application", filters: {namespace_id: "<namespace_id>", limit: 100}}`

### Notes
- Paginated response with `paging` and `results`
- Does NOT include `metadata` - requires an individual read by ID
- Exclude inactive or archived applications from the results before showing them

---

## @endpoint template (list)

Lists available technology templates for creating applications. Tool:
`np_list {entity: "template", filters: {…}}`.

### Parameters
- `target_nrn` (query, recommended): Namespace NRN to filter applicable templates
- `limit` (query): Maximum results (default 30, use 200 to get all)
- `status` (query): declared by the server; use `active`
- `global_templates` (query): `true` includes global Nullplatform templates besides the org's. Not
  declared by the server's catalog: if reported as ignored, check whether `organization: null` templates are in the result

### Response
```json
{
  "paging": {},
  "results": [
    {
      "id": 1220542475,
      "name": "NodeJS + Fastify",
      "status": "active",
      "url": "https://github.com/nullplatform/technology-templates-nodejs-container",
      "organization": null,
      "account": null,
      "tags": ["javascript", "fastify", "backend"],
      "rules": {},
      "components": [{"type": "language", "id": "javascript", "version": "es6"}]
    }
  ]
}
```

### Navigation
- **← from application**: `template_id` in the application → `np_read {entity: "template", id}` (not documented; use the list)

### Example
`np_list {entity: "template", filters: {limit: 200, target_nrn: "organization=X:account=Y:namespace=Z", status: "active"}}`

### Notes
- Templates with `organization: null` are global Nullplatform templates
- Templates with `organization` and `account` are org/account-specific
- Show only `status: "active"` to the user
- The `rules` field may contain name and repository path validation rules
- `components` describes the technology (language, framework, runtime)
