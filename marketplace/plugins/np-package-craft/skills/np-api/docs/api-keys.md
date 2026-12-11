# API Keys

Credentials for programmatic access to the Nullplatform API.

## @endpoint api_key (read)

Gets details of a specific API key. Tool: `np_read {entity: "api_key", id}`.

### Parameters
- `id` (path, required): Numeric ID of the API key

### Response
- `id`: Numeric ID
- `name`: Descriptive name of the key
- `api_key`: Token (partially hidden, e.g., `np_...xxxx`)
- `grants`: Array of assigned permissions
  - `nrn`: NRN of the context where the permission applies
  - `role_slug`: Identifier of the assigned role
- `tags`: Array of key-value tags (`key`, `value`)
- `created_at`: Creation timestamp

### Known Roles
| Role Slug | Description |
|-----------|-------------|
| `controlplane:agent` | Communication with the control plane |
| `ops` | Execute operations and commands |
| `developer` | Development access |
| `secrets-reader` | Read secrets and parameters |
| `secops` | Security operations |

### Navigation
- **→ roles**: `grants[].role_slug` indicates assigned permissions
- **← notification_channel**: The `agent` type channel references an API key

### Example
`np_read {entity: "api_key", id: "12345"}`

```json
{
  "id": 12345,
  "name": "SCOPE_DEFINITION_AGENT_ASSOCIATION",
  "api_key": "np_...8a4f",
  "grants": [
    {"nrn": "organization=1:account=2", "role_slug": "controlplane:agent"},
    {"nrn": "organization=1:account=2", "role_slug": "ops"}
  ],
  "tags": [{"key": "managed-by", "value": "IaC"}],
  "created_at": "2025-01-25T10:30:00Z"
}
```

### Notes
- The complete secret value is only shown when creating the key
- Keys created by Terraform have tag `managed-by: IaC`
- For notification channels, the API key needs at least `controlplane:agent` + `ops`

---

## @endpoint api_key (list)

Lists API keys. Tool: `np_list {entity: "api_key", filters: {…}}`.

### Parameters
- `name` (query, optional): Filter by name
- `owner_id` (query, optional): Filter by owner
- `limit`, `offset` (query, optional): Pagination (default limit 30)
- `nrn` (query): the original filtered by NRN, but the server's catalog does not declare it for
  this operation: it is ignored and reported back. Filter `grants[].nrn` yourself.

### Response
```json
{"paging": {"total": 5, "offset": 0, "limit": 30},
 "results": [{"id": 12345, "name": "SCOPE_DEFINITION_AGENT_ASSOCIATION", "grants": [...], "tags": [...], "created_at": "..."}]}
```

### Navigation
- **→ detail**: `results[].id` → `np_read {entity: "api_key", id}`

### Examples
- Search by name: `np_list {entity: "api_key", filters: {name: "SCOPE_DEFINITION_AGENT_ASSOCIATION"}}`
- With pagination: `np_list {entity: "api_key", filters: {limit: 10, offset: 0}}`

### Notes
- Without filters returns keys accessible to the current user
- Paginated response with `paging` and `results`

---

## Common use cases

### Diagnose notification channel permissions

When a scope fails with "You're not authorized":

1. Get the scope's channel: `np_read {entity: "notification/channel", id: "<channel_id>"}`
2. Search the API key by name (visible in the channel): `np_list {entity: "api_key", filters: {name: "SCOPE_DEFINITION_AGENT_ASSOCIATION"}}`
3. View the grants: `np_read {entity: "api_key", id: "<api_key_id>"}`
4. Verify it has `controlplane:agent` + `ops`

### Compare API keys

To verify differences between a channel's API key and the agent's: `np_read {entity: "api_key", id}`
for each (channel key created by Terraform vs the agent's key). The agent's typically has more roles.
