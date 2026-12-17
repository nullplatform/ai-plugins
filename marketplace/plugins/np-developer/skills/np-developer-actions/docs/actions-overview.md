# Developer operations: nullplatform API

Multi-step flows for developers. Reads use `np_list` / `np_read` (or the lake); writes use `np_create` / `np_update` / `np_patch` / `np_delete`, which go through only if this connection's token allows them.

## Documented operations

| Operation | Doc | Tool | Description |
|---|---|---|---|
| Create service | `services.md` | `np_create {entity: "service"}`, then `np_create {entity: "service/action"}` when the specification has a `create` action you trigger | Provision infrastructure (DB, queue, cache) |
| Create scope | `scopes.md` | `np_create {entity: "scope"}` | Create a scope: discover types, dimensions, capabilities |
| Deploy | `deployments.md` | `np_create {entity: "deployment"}` | Create a deployment choosing build/release and target scope |
| Create parameter | `parameters.md` | `np_create {entity: "parameter"}` | Environment variable at application or scope level |
| Change parameter | `parameters.md` | `np_patch {entity: "parameter"}` | Change name/secret of an existing parameter |
| Delete parameter | `parameters.md` | `np_delete {entity: "parameter"}` | Delete a parameter |
| Link service | `service-links.md` | `np_create {entity: "link"}`, then `np_create {entity: "link/action"}` when the link specification has a `create` action you trigger | Link an existing, available service to the application |
| Delete link | `service-links.md` | `np_create {entity: "link/action"}` when the link specification has a `delete` action you trigger, otherwise `np_delete {entity: "link"}` | Delete an existing link |
| Delete service | `services.md` | `np_create {entity: "service/action"}` when the specification has a `delete` action you trigger, otherwise `np_delete {entity: "service"}` | Delete a service (with a `delete` action, a direct delete is refused) |
| Custom action (service) | `custom-actions.md` | `np_create {entity: "service/action"}` | Custom action defined in the service specification |
| Custom action (link) | `custom-actions.md` | `np_create {entity: "link/action"}` | Custom action defined in the link specification |
| Create application | `applications.md` | `np_create {entity: "application"}` | New application in a namespace with template and metadata |
| Change scope | `scopes.md` | `np_patch {entity: "scope"}` | Capabilities, requested_spec, tier, asset_name, name |
| Delete scope | `scopes.md` | `np_delete {entity: "scope"}` | Delete a scope and all its infrastructure |
| Create release | `deployments.md` | `np_create {entity: "release"}` | Release from a build (needed to deploy) |

## General flow

Every operation follows the same pattern:

1. **Discovery**: query the API for ids, available options, schemas
2. **Ask**: have the user choose options
3. **Confirm**: show the full body and ask for confirmation
4. **Execute**: the write tool with the confirmed body
5. **Verify**: read the state after execution and diagnose if it failed

## Critical rule

**ALWAYS confirm with the user BEFORE any write.**

Show:
- **WHAT**: tool + entity + full body
- **WHY**: reason for the operation
- Ask: "Proceed?"
