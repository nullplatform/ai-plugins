# Scopes

Scopes represent environments/targets for deployments (qa, staging, prod).

## @endpoint scope (read)

Gets details of a scope. Tool: `np_read {entity: "scope", id}`.

### Parameters
- `id` (path, required): Scope ID
- `include_messages` (query): includes `messages[]` with scope errors and events.
  `np_read {entity: "scope", id, filters: {include_messages: true}}`.

### Response
- `id`: Numeric ID
- `name`: Scope name (changes to `deleted-{timestamp}-{name}` when deleted)
- `status`: active | unhealthy | deleted | failed | updating | stopped | stopping | creating | pending
- `application_id`: Application ID
- `asset_name`: Associated asset name (e.g., `docker-image-asset`, `lambda-asset`). **CRITICAL for deployments**: if `null`, deployments fail with a confusing error. Must be set before deploying
- `instance_id`: Associated service ID (**important for getting deployment actions**)
- `active_deployment`: Active deployment ID (**ONLY in individual read, NOT in listings**)
- `current_active_deployment`: Active deployment ID (same as active_deployment)
- `nrn`: organization=X:account=Y:namespace=Z
- `provider`: Scope type identifier. Can be:
  - **Legacy (fixed string)**: `AWS:SERVERLESS:LAMBDA`, `AWS:WEB_POOL:EKS`, `AWS:WEB_POOL:EC2INSTANCES`
  - **New (UUID)**: reference to a `service_specification` that defines the capabilities schema
- `dimensions`: Scope classification
  - `environment`: dev | qa | staging | prod
  - `country`: us | mx | ar | br
  - `compliance`: banxico | pci | hipaa
- `capabilities`: **depends on provider** - each service_specification defines its own schema. Typical K8s example:
  - `scheduled_stop`: auto-stop config (enabled, timer in seconds)
  - `auto_scaling`: HPA config (min_amount, max_amount, cpu, memory)
  - `health_check`: probe config
  - `logs`: provider and throttling
  - Full K8s schema: [nullplatform/scopes](https://github.com/nullplatform/scopes/blob/main/k8s/specs/service-spec.json.tpl)
- `specification.replicas`: Default replicas
- `specification.resources`: memory, cpu
- `stops_at`: Next auto-stop timestamp (if scheduled_stop enabled)

### Navigation
- **→ application**: `application_id` → `np_read {entity: "application", id}`
- **→ deployments**: `np_list {entity: "deployment", filters: {scope_id: "<id>"}}`
- **→ deployment actions**: `instance_id` → `np_list {entity: "service/action", params: {serviceId: "<instance_id>"}}`
- **→ instances**: pods of the scope: `needs CLI: listing the instances of a scope` (no tool; see `telemetry.md`)
- **→ namespace**: extract namespace_id from NRN
- **← application**: `np_list {entity: "scope", filters: {application_id}}`

### Example
`np_read {entity: "scope", id: "5"}`

With error messages (useful for diagnosing delete or creation failures):
`np_list {entity: "scope", filters: {application_id: "<app_id>", include_messages: true}}`, take scope `5`.

### Notes
- **`include_messages`**: includes the `messages[]` array with scope errors and events. Without it, `messages` comes empty. Useful for diagnosing scopes in `failed` status (e.g., deprovisioning errors like "Error deleting ingress...")
- `instance_id` is key for getting deployment actions via the `service/action` list of that service
- When scope is deleted, name changes to `deleted-{timestamp}-{original-name}`
- `status: active` does NOT change when scope auto-stops - only metrics show 0
- Deleted scopes cannot be recovered - must be recreated
- **IMPORTANT**: `active_deployment` and `current_active_deployment` ONLY appear in the individual read, NOT in listings
- **IMPORTANT**: `asset_name` must be set for deployments to work. If `null`, creating a deployment fails with `"The scope and the release belongs to different applications"`. Fix: `np_patch {entity: "scope", id, body: {asset_name: "docker-image-asset"}}` (a write; confirm with the user first)

---

## @endpoint scope (list)

Lists scopes of an application. Tool: `np_list {entity: "scope", filters: {…}}`.

### Parameters

- `application_id` (query, required): Application ID
- `status` (query): Filter by status (active, deleted, etc.)
- `limit`, `offset` (query): Pagination
- also declared by the server: `include_messages`, `type`, `nrn`, `name`, `slug`, `dimensions`, `sort`

### Response

Paginated object:

```json
{"paging": {"total": 3, "offset": 0, "limit": 30},
 "results": [{"id": 5, "name": "qa private", "status": "active", "...": "..."}]}
```

### Example

- `np_list {entity: "scope", filters: {application_id: "4"}}`
- Only active scopes: `np_list {entity: "scope", filters: {application_id: "4", status: "active"}}`

### Notes

- Returns object with `paging` and `results` (like other endpoints)
- Deleted scopes may NOT appear in the list by default
- **IMPORTANT**: The listing does NOT include `active_deployment` - use an individual read to obtain it
- To filter by provider, see the next section (the original found no provider filter on this endpoint)

---

## Listing scopes by provider

The `scope` list has no provider filter. To list all organization scopes by provider:

### Method: via `service` (type=scope)

Each scope with UUID provider has an associated service where `specification_id` = provider.

1. List all `type=scope` services of the org (wildcard NRN):
   `np_list {entity: "service", filters: {nrn: "organization={org_id}:account=*", type: "scope", limit: 1500}}`
2. Keep those with `specification_id` = the provider UUID. It is a declared filter, so it can go in
   step 1: `filters: {…, specification_id: "00000008-..."}`; if the result is not narrowed, filter yourself.
   For each, take `name`, `status` and `scope_id` (the part of `entity_nrn` after `scope=`).

### Useful service (type=scope) fields

- `specification_id`: Provider UUID (service_specification)
- `entity_nrn`: contains the scope's complete NRN
- `attributes`: equivalent to scope's `capabilities`
- `status`: active | failed | creating | etc

### Example: find scopes without certain capabilities

From the services of one `specification_id`, keep those whose `attributes` has no
`traffic_management` key (or the capability you compare against a reference scope), and report `name`
and `scope_id` (from `entity_nrn`).

### UI URL

To build a scope's UI URL: `https://{organization_slug}.app.nullplatform.io/{entity_nrn}`

---

## @endpoint scope_type (list)

Lists available scope types for an application. This endpoint replaces
the use of `service_specification` for discovering scope types. Tool:
`np_list {entity: "scope_type", filters: {nrn, status, include}}`.

### Parameters

- `nrn` (query, required): application NRN (e.g., `organization=123:account=456:namespace=789:application=101`)
- `status` (query): Filter by status (e.g., `active`)
- `include` (query): Additional fields to include (e.g., `capabilities,wildcard,available`)
- also declared: `type`, `provider_type`, `provider_id`, `name`

### Response

Array of scope types:

```json
[
  {
    "id": 123,
    "type": "web_pool_k8s",
    "name": "Kubernetes",
    "description": "Docker containers on pods",
    "provider_type": "null_native",
    "provider_id": "AWS:WEB_POOL:EKS",
    "available": true,
    "parameters": {"schema": {...}}
  }
]
```

### Key fields

- `id`: Numeric type ID
- `type`: Technical type — `web_pool`, `web_pool_k8s`, `serverless`, `custom`
- `name`: Friendly name (e.g., "Kubernetes", "Scheduled Task", "Server instances")
- `description`: Type description
- `provider_type`: `null_native` (built-in types) or `service` (custom types via service_specification)
- `provider_id`: Provider ID for creating the scope — can be fixed string (`AWS:WEB_POOL:EKS`) or UUID
- `available`: Boolean — indicates if the type is available for the current application/account
- `parameters.schema`: Capabilities JSON schema (mainly for `custom` type)

### Navigation

- **→ scope creation**: `type` and `provider_id` are used in `np_create {entity: "scope", body}` (`skills/np-developer-actions`)
- **→ capabilities**: for native types, the capability list is `needs CLI: listing the capabilities a native scope type accepts` (no tool; see `scope capabilities` below)
- **← application**: filter by application NRN

### Example

`np_list {entity: "scope_type", filters: {nrn: "organization=1:account=2:namespace=3:application=4", status: "active", include: "capabilities,wildcard,available"}}`

### Notes

- **Only show types with `available: true`** to the user — the rest are not enabled
- Types vary between organizations/accounts — never assume specific types exist
- For `custom` type, `provider_id` is a UUID referencing a `service_specification`
- For native types (`web_pool_k8s`, `serverless`), `provider_id` is a fixed string
- The scope_type's `type` field is used directly as `type` when creating the scope

---

## @endpoint scope capabilities (no tool)

Lists configurable capabilities for a target (scope, deployment, etc.). Used to discover what
can be configured when creating a native scope type.

`needs CLI: listing the capabilities a native scope type accepts` — no tool does it yet: read
the `capabilities` of an existing scope instead (last note below). The
knowledge stays so a scope body can be interpreted:

### Parameters

- `nrn` (query, required): application NRN
- `target` (query, required): Capabilities target (e.g., `scope`)

### Response

Array of capabilities:

```json
[
  {
    "id": 456,
    "slug": "auto_scaling",
    "name": "Auto Scaling",
    "target": "scope",
    "definition": {
      "type": "object",
      "properties": {
        "enabled": {"type": "boolean"},
        "instances": {
          "type": "object",
          "properties": {
            "amount": {"type": "integer"},
            "min_amount": {"type": "integer"},
            "max_amount": {"type": "integer"}
          }
        }
      }
    }
  }
]
```

### Key fields

- `id`: Numeric capability ID
- `slug`: Identifier used as **key in the capabilities object** when creating a scope
- `name`: Friendly name
- `target`: Target it applies to (e.g., `scope`)
- `definition`: JSON schema defining the capability value structure

### Common capabilities for K8s scopes

| Slug | Name | Description |
|------|------|-------------|
| `visibility` | Visibility | Public/private visibility (create only) |
| `listener_protocol` | Listener Protocol | HTTP/gRPC protocol |
| `memory` | Memory | Memory in GB |
| `kubernetes_processor` | Kubernetes Processor | CPU in millicores |
| `auto_scaling` | Auto Scaling | HPA: instances, CPU%, memory% |
| `health_check` | Health Check | Health probes (path, timeout, interval) |
| `logs` | Logs | Log provider and throttling |
| `metrics` | Metrics | Metrics providers |
| `continuous_delivery` | Continuous Delivery | Auto-deploy from branches |
| `scheduled_stop` | Scheduled Stop | Auto-stop after inactivity |

### Notes

- Capabilities apply to **native** types (`web_pool_k8s`, `serverless`, `web_pool`)
- For `custom` types, capabilities are defined in `scope_type.parameters.schema`
- Each capability's `slug` is used as key in the `capabilities` object of the scope body
- Each capability has its own JSON schema in `definition` describing the expected structure
- An existing scope's `capabilities` (or, for UUID providers, the `attributes` of its `type=scope` service) show the shape in use
