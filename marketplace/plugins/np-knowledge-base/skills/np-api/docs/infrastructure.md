# Infrastructure (Organization, Account, Namespace, Provider, Agent)

Infrastructure entities and organizational hierarchy.

## @endpoint organization (read)

Gets details of an organization. Tool: `np_read {entity: "organization", id}`.

### Parameters
- `id` (path, required): Organization ID

### Response
- `id`: Numeric ID
- `name`: Organization name
- `settings`: Org-level configuration

### Navigation
- **→ accounts**: `np_list {entity: "account", filters: {organization_id: "<id>"}}`

### Example
`np_read {entity: "organization", id: "1"}`

---

## @endpoint organization list (no tool)

Lists organizations. `needs CLI: listing organizations` — no tool does it (only one
organization can be read, `np_read {entity: "organization", id}`). The session's organization id is in `np_auth_status`.

---

## @endpoint account (read)

Gets details of an account. Tool: `np_read {entity: "account", id}`.

### Parameters
- `id` (path, required): Account ID

### Response
- `id`: Numeric ID
- `name`: Account name
- `slug`: URL-friendly identifier
- `status`: Status
- `organization_id`: Parent organization ID
- `settings`: Configuration (region, tier)
- `created_at`, `updated_at`: Timestamps

### Navigation
- **→ organization**: `organization_id` → `np_read {entity: "organization", id}`
- **→ namespaces**: `np_list {entity: "namespace", filters: {account_id: "<id>"}}`
- **← organization**: part of the NRN

### Example
`np_read {entity: "account", id: "2"}`

---

## @endpoint account (list)

Lists accounts of an organization. Tool: `np_list {entity: "account", filters: {organization_id}}`.

### Parameters
- `organization_id` (query, required): Organization ID, from `np_auth_status`
- `limit`, `offset` (query): Pagination (default limit 30)
- `status` (query): active, inactive. Not declared by the server: filter the result yourself.

### Response
```json
{
  "paging": {"total": 8, "offset": 0, "limit": 30},
  "results": [
    {
      "id": 2,
      "name": "main",
      "organization_id": 1,
      "repository_prefix": "acme",
      "repository_provider": "github",
      "status": "active",
      "slug": "acme-main",
      "nrn": "organization=1:account=2"
    }
  ]
}
```

### Navigation
- **← organization**: `organization_id` from `np_auth_status`
- **→ namespaces**: `np_list {entity: "namespace", filters: {account_id: "<id>"}}`

### Example
`np_list {entity: "account", filters: {organization_id: "1"}}`

### Notes
- This is the first bootstrap step: session → accounts → namespaces → applications
- `repository_prefix` and `repository_provider` indicate where app repos are created
- Paginated response with `paging` and `results`

---

## @endpoint namespace (read)

Gets details of a namespace. Tool: `np_read {entity: "namespace", id}`.

### Parameters
- `id` (path, required): Namespace ID

### Response
- `id`: Numeric ID
- `name`: Namespace name
- `slug`: URL-friendly identifier
- `status`: Status
- `account_id`: Parent account ID
- `nrn`: Complete NRN
- `configuration`: region, cluster settings
- `metadata`: Additional properties

### Navigation
- **→ account**: `account_id` → `np_read {entity: "account", id}`
- **→ applications**: `np_list {entity: "application", filters: {namespace_id: "<id>"}}`

### Example
`np_read {entity: "namespace", id: "3"}`

---

## @endpoint namespace (list)

Lists namespaces of an account. Tool: `np_list {entity: "namespace", filters: {account_id}}`.

### Parameters
- `account_id` (query, required): Account ID, from the account list
- `limit`, `offset` (query): Pagination (default limit 30)
- `status` (query): active, inactive. Not declared by the server: filter the result yourself.

### Response
```json
{
  "paging": {"total": 143, "offset": 0, "limit": 30},
  "results": [
    {
      "id": 3,
      "name": "Demos",
      "account_id": 2,
      "slug": "demos",
      "status": "active",
      "nrn": "organization=1:account=2:namespace=3"
    }
  ]
}
```

### Navigation
- **← account**: `account_id` → `np_read {entity: "account", id}`
- **→ applications**: `np_list {entity: "application", filters: {namespace_id: "<id>"}}`

### Example
`np_list {entity: "namespace", filters: {account_id: "2", limit: 50}}`

### Notes
- Second bootstrap step: session → accounts → **namespaces** → applications
- Paginated response with `paging` and `results`
- A namespace may have no applications (e.g., newly created namespace)

---

## @endpoint provider (list)

Lists providers (configured cloud provider instances). Tool:
`np_list {entity: "provider", filters: {nrn, show_descendants, limit}}`.

### Parameters
- `nrn` (query, required): Base NRN
- `show_descendants` (query): **snake_case** - includes providers from lower hierarchy
- `limit` (query): Maximum results

### Example
`np_list {entity: "provider", filters: {nrn: "organization=1", show_descendants: true, limit: 200}}`

### Notes
- Use `show_descendants` (**snake_case**) NOT `showDescendants`
- Without `show_descendants` only returns providers at the specified NRN level

---

## @endpoint provider_specification (list)

Lists available provider specifications. Tool: `np_list {entity: "provider_specification", filters: {nrn}}`.

### Parameters
- `nrn` (query): NRN to filter

### Example
`np_list {entity: "provider_specification", filters: {nrn: "organization=1"}}`

(The providers service's host is resolved by the server.)

---

## @endpoint controlplane/agent (list)

Lists agents (runtime agents on client infrastructure). Tool:
`np_list {entity: "controlplane/agent", filters: {…}}`.

Agents are lightweight outbound-only services that connect the client's infrastructure
with Nullplatform. They connect to `agents.nullplatform.com:443` and poll for tasks that
match their tags.

### Parameters
- `organization_id` (query): Organization ID
- `account_id` (query): Account ID
- `nrn` (query): Alternative NRN (e.g., `organization=1:account=2`)
- `status`, `tags` (query): declared by the server

### Response
```json
{
  "results": [
    {
      "id": "uuid",
      "name": "my-agent-name",
      "nrns": ["organization=1:account=2"],
      "status": "active",
      "capabilities": [],
      "tags": {"cloud": "aws", "region": "us-east-1"},
      "heartbeat": "2026-02-25T10:00:00Z",
      "version": "1.2.3",
      "channel_selectors": {}
    }
  ]
}
```

### Key fields
- `id`: Agent UUID
- `name`: Agent name
- `nrns[]`: Array of NRNs where the agent is registered (can be in multiple accounts)
- `status`: `active` | others
- `capabilities`: Agent capabilities
- `tags`: Tags for routing. Tasks are routed to the agent whose tags match
- `heartbeat`: Last heartbeat — useful to verify if the agent is alive
- `version`: Agent version

### Agent notification channels

Agents can process platform notifications by executing scripts on the client's infrastructure.
There are two types of notification channels for agents:

| Type | Description |
|------|-------------|
| `agent` | Executes a local script on the infrastructure where the agent runs |
| `http` | Makes an HTTP request to a remote handler |

Agent notification channels are configured in `notification/channel` with `type: agent` or
`type: http`. The agent polls for notifications matching its tags and processes them.

### Authentication
Agents require an API key with `controlplane:agent` and `ops` roles to register
and authenticate with the control plane.

### Examples
- By organization and account: `np_list {entity: "controlplane/agent", filters: {organization_id: "1", account_id: "2"}}`
- By NRN: `np_list {entity: "controlplane/agent", filters: {nrn: "organization=1:account=2"}}`
- One agent: `np_read {entity: "controlplane/agent", id}`

### Notes
- Agents are outbound-only: they connect to Nullplatform, not the other way around
- Tag-based routing: agents only process tasks that match their tags
- Supports deployment via: Helm, Docker, binary, serverless
- If an agent has no recent heartbeat, it's down or disconnected
- Running commands on an agent: `agent-commands.md`
