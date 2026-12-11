# Nullplatform API - Concepts and Entities

## Main Hierarchy

```
Organization
  └── Account
        ├── Namespace
        │     ├── Application
        │     │     ├── Build → Asset (container image)
        │     │     ├── Release (build + runtime config)
        │     │     ├── Scope (environment: qa/staging/prod)
        │     │     │     ├── Deployment → DeploymentGroup
        │     │     │     │     └── Deployment Action (blue-green steps)
        │     │     │     └── Parameter (env vars per scope)
        │     │     ├── Service Link → Service Link Action
        │     │     ├── Telemetry (Logs, Metrics)
        │     │     └── Catalog/Metadata (tags, schemas)
        │     ├── Service (database, cache, load balancer, etc)
        │     │     ├── Service Specification (template/blueprint)
        │     │     │     ├── Link Specification
        │     │     │     └── Action Specification
        │     │     └── Service Action (provision, update, delete)
        │     └── Approval → Approval Action → Policy
        ├── Provider (AWS, GCP, Azure)
        └── Agent (runtime on client infrastructure)
```

## NRN-associated Entities (any level)

These entities are created at a specific NRN level and cascade to children.
They are not fixed to a hierarchy level.

| Entity | Description | See docs |
|--------|-------------|----------|
| **Dimension** | Variation axes (environment, country, region). Cascade to NRN children | `dimensions.md` |
| **Entity Hook** (Action) | Lifecycle interceptors (before/after create/write/delete) | `entity-hooks.md` |
| **Notification Channel** | Alert destination: Slack, email, webhook, agent | `workflows.md` |
| **NRN Config** | Hierarchical key-value store with inheritance and merge (potentially deprecated) | `nrn.md` |
| **Runtime Configuration** | Reusable environments for scopes (potentially deprecated) | `runtime-configuration.md` |

## Cross-cutting Entities

| Entity | Description |
|--------|-------------|
| **Agent** | Outbound-only runtime on client infrastructure, executes commands via control plane. See `infrastructure.md` |
| **Agent Command** | Remote command executed via control plane (e.g., diagnostic dump). See `agent-commands.md` |
| **Template** | Application template (React, Node.js, Java, etc) |
| **Catalog Specification** | Per-entity metadata schema (formerly "Metadata Specification"). See `metadata.md` |
| **Report** | Analytics and compliance reports |
| **User** | Human users and service accounts |
| **API Key** | Programmatic credentials with assigned roles (grants). See `api-keys.md` |

## Entity names, not URLs

The public API is a gateway that routes to several microservices
(core, metadata, notifications, providers, reports). The server resolves which one owns an
operation from the **entity name** (`np_list {entity: "metadata/metadata_specification"}`,
`np_list {entity: "notification/channel"}`): never build a URL. `np_describe {entity}` shows the
operations each entity has.

## Key Concepts

### Dimension
Variation axes defined at a **specific NRN level** (not necessarily organization).
Cascade downward to NRN children. The same dimension cannot exist in a parent-child relationship (but can in siblings).
- `environment`: prod, staging, qa, dev
- `country`: us, mx, ar, br
- `compliance`: banxico, pci, hipaa

See `dimensions.md` for endpoints and details.

### Capability
Configurable features per scope:
- `scheduled_stop`: Auto-stop after inactivity (timer in seconds)
- `auto_scaling`: HPA configuration (min, max, cpu threshold)
- `health_check`: K8s probe configuration
- `logs`: Log provider and throttling

### Resource Specification
Resource allocation for containers:
- CPU: in millicores (300m = 0.3 cores)
- Memory: in binary units (512Mi, 1Gi)

### NRN (Nullplatform Resource Name)
Unique hierarchical identifier for any resource:
```
organization=123:account=456:namespace=789:application=101:scope=202
```

**NRN as configuration scope**: Many entities (dimensions, entity hooks, notification
channels, runtime configurations) are created at an NRN level and cascade to children. Children
inherit and can extend (but not duplicate) the parent's configuration.

**NRN as config store** (potentially deprecated): the `nrn` entity works as a hierarchical
key-value store with automatic inheritance, JSON object merge, namespaces and profiles.
Recommended to use platform settings/providers instead.

**Wildcards**: Some endpoints support wildcards in NRN (`account=*`) to scan
all children of a level.

### Status Lifecycle

**Scope**: pending → creating → active → updating → stopped → deleted | failed | unhealthy

**Deployment**: pending → provisioning → deploying → finalizing → finalized | rolled_back | canceled | failed

**Build**: pending → running → success | failed | canceled

**Service**: pending → active → updating → deleting | failed

**API Key**: active → revoked

## Tools

| Original | Tool |
|----------|------|
| `np-api` (this entity map) | `np_skill_read {name: "np-api", path: "docs/concepts.md"}` |
| `np-api check-auth` | `np_auth_status` |
| `np-api search-endpoint <term>` | `np_describe {query: "<term>"}` |
| `np-api describe-endpoint <endpoint>` | `np_describe {entity: "<entity>", include_body_schema: true}` |

Examples: `np_describe {query: "deployment"}` lists the deployment endpoints;
`np_describe {entity: "deployment"}` documents them; `np_read {entity: "application", id: "123"}`.

## Bootstrap - Discovery from the session

The only guaranteed data at startup is the `organization_id`, which `np_auth_status` returns.
Accounts, namespaces, or applications may not always exist.

The discovery chain to navigate the hierarchy is:

```
organization_id (np_auth_status)
  → np_list {entity: "account", filters: {organization_id}}       → list accounts
    → np_list {entity: "namespace", filters: {account_id}}         → list namespaces
      → np_list {entity: "application", filters: {namespace_id}}   → list applications
```

### Complete example

1. `np_auth_status` → organization id, e.g. `1`
2. `np_list {entity: "account", filters: {organization_id: "1"}}` → accounts with id, name, slug, status, repository_prefix, nrn
3. Choose an account: `np_list {entity: "namespace", filters: {account_id: "2", limit: 50}}` → namespaces with id, name, slug, status, nrn
4. Choose a namespace: `np_list {entity: "application", filters: {namespace_id: "3", limit: 100}}` → applications with id, name, slug, status, template_id, repository_url, nrn

### Notes
- Each level may have no children (e.g., namespace without applications if we're creating the first one)
- `status` is not a declared filter of `account`/`namespace`/`application` lists: from the result, keep the `active` ones
- All list responses are paginated with `paging` and `results`
- Each entity's `nrn` contains the complete hierarchy up to that level
