# Runtime Configuration

Runtime configurations allow provisioning reusable environments that decouple
infrastructure (DevOps) from application operation (Developers). They function as
"search facets for scopes": dimension attributes are defined and developers
select combinations when creating scopes.

**DEPRECATION NOTE**: This feature may be removed in the future. Nullplatform recommends
using platform settings and providers instead.

## Concept

- Scopes alone are sufficient for simple scenarios
- Runtime configurations address complex infrastructure (e.g., production in different cloud accounts)
- Require that dimensions and their values exist BEFORE creating the runtime configuration
- Values are stored internally as NRN API profiles

## @endpoint runtime_configuration (list)

Lists runtime configurations. Tool: `np_list {entity: "runtime_configuration", filters: {nrn: "<nrn>"}}`.

### Parameters
- `nrn` (query, required): NRN
- `limit`, `offset` (query)

### Response
Structure to be confirmed — the endpoint requires elevated permissions with developer tokens.
With standard API keys it returns `"You're not authorized to perform this operation."`.

### Example
`np_list {entity: "runtime_configuration", filters: {nrn: "organization=<org>:account=<acc>"}}`
(requires elevated permissions: admin or platform team). `np_read {entity: "runtime_configuration", id}` reads one.

### Notes
- Without NRN returns `"NRN is required for this endpoint"`
- With developer NRN returns `"You're not authorized to perform this operation."`
- Probably contains runtime configurations injected into scopes/deployments
- Different from `parameters` which are explicit environment variables
- Requires investigation with an admin or platform team token to fully document
- **Potentially deprecated** — consider using providers and platform settings

## Relationship with scopes

Runtime configurations are assigned to scopes via two operations:
- Assign a runtime config to a scope
- Remove a runtime config from a scope

These operations are documented in the official documentation but require elevated permissions.
`needs CLI: assigning a runtime configuration to a scope, or removing it` — no tool does either
yet: tell the user, and point them to the official documentation (`np_docs_search {query: "runtime configuration"}`).

## Relationship with dimensions

Runtime configurations depend on the dimensions system:
1. Create dimensions and their values first (`dimension`, see `dimensions.md`)
2. Create the runtime configuration referencing those dimensions
3. Scopes that match the dimensions inherit the configuration
