# Link Provisioning Flow

## Diagram

```
UI/API creates link: np_create {entity: "link"} -> status: pending
  -> UI/API creates action instance: np_create {entity: "link/action"}
  -> Service API -> SNS/SQS -> Lambda -> Notification API -> agents-api -> agent
  -> np-agent: entrypoint detects IS_LINK_ACTION=true, ACTION_SOURCE=link
  -> handler "link" maps create->link, update->link-update, delete->unlink
  -> np service workflow exec --workflow <link|link-update|unlink>.yaml
     Step 1: build_context (extract service + link data)
     Step 2: build_permissions_context (derive ARNs, set permissions module)
     Step 3: do_tofu (apply permissions/)
     Step 4: write_link_outputs (optional, write credentials)
```

## Actions are NOT Automatic

`use_default_actions: true` creates action **specifications** (templates), NOT instances.

The UI creates action instances automatically when a user clicks "Create Link". But when testing via API, you must create them manually (writes need this connection's token to allow them; confirm with the user first):

1. Find action specifications for the link spec:
   `np_list {entity: "action_specification", filters: {link_specification_id: "<link_spec_id>"}}`
2. Create the action instance (find the "create" spec in the result):
   `np_create {entity: "link/action", params: {linkId: "<link_id>"}, body: {specification_id: "<create_action_spec_id>"}}`

Same pattern for services: `np_create {entity: "service/action", params: {serviceId: "<service_id>"}, body: {specification_id: "<spec_id>"}}`.

## Service vs Link Comparison

| Aspect | Service | Link |
|--------|---------|------|
| Notification source | `service` | `service` (same!) |
| Handler | `./service` | `./link` |
| Workflow | `create.yaml` | `link.yaml` / `link-update.yaml` / `unlink.yaml` |
| Terraform module | `deployment/` | `permissions/` |
| Outputs | write_service_outputs | write_link_outputs |

## Permissions Patterns

These are patterns for the scripts of the service (they run on the agent, not here). The agent writes them into the files it returns to the user.

### Derive names from $CONTEXT — no API calls

The `$LINK` object contains scope slug, app slug, and entity attributes. Use them to build deterministic names without calling the API:

- `SCOPE_SLUG` = `$LINK.scope.slug` (default `""`)
- `APP_SLUG` = `$LINK.entity.slug` (default `""`)
- `APP_NRN` = `$LINK.entity.nrn` (default `""`)

Build resource names from these fields — **always use `sanitize_name()`** to truncate (see `np-service-workflows` docs/build-context-patterns.md):
```bash
IAM_USER_NAME=$(sanitize_name "${SERVICE_NAME}-${LINK_ID}" 64 "$LINK_ID")
POLICY_NAME=$(sanitize_name "${SERVICE_NAME}-${SCOPE_SLUG}-${APP_SLUG}" 128 "$LINK_ID")
BUCKET_ARN="arn:aws:s3:::${BUCKET_NAME}"  # ARN from name, not from .service.attributes
```

### app_role_name fallback (from $LINK, not API)

`APP_ROLE_NAME` = `$LINK.entity.attributes.role_name`, else `$LINK.scope.attributes.role_name`, else `""`. If still empty, read `app_role_name` from `values.yaml` with `yaml_value "app_role_name" "" "$VALUES"`.

Make optional in terraform: `count = var.app_role_name != "" ? 1 : 0`

### State per link

Each link gets its own tfstate:
```bash
TOFU_INIT_VARIABLES="-backend-config=key=services/${SERVICE_NAME}/links/${LINK_ID}.tfstate"
```

## Link Attributes vs Parameters

On first link action, `.link.attributes` may be empty. User-chosen values (e.g., `accessLevel`) come in `.parameters`: take `$LINK.attributes.accessLevel` (default `read-write`); if it is `read-write`, take `$CONTEXT.parameters.accessLevel` (default `read-write`) instead.

## Export of Credentials

Fields in link spec with `export: true` or `export: {secret: true}` become env vars in the linked app. See `np-service-specs` docs/export-parameters.md for details.
