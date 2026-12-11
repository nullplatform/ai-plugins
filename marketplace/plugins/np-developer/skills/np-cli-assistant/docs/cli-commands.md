# CLI Command Reference

Source of truth for what is and isn't supported by the `np` CLI. Detailed per-resource commands and flags are in `resources/`.

The agent cannot run `np`: every command below is something the user runs. The agent returns the command text, or answers the read with the API tools (`np_list`, `np_read`).

## Resource Reference

| Resource | Commands | Reference |
|----------|----------|-----------|
| [account](resources/account.md) | 5 | create, delete, list, read, update |
| [application](resources/application.md) | 6 | create, current, list, patch, read, update |
| [approval](resources/approval.md) | 18 | actions, policies, is_required |
| [asset](resources/asset.md) | 4 | create, list, push, read |
| [build](resources/build.md) | 8 | asset-url, create, list, patch, read, start, update |
| [deployment](resources/deployment.md) | 4 | create, list, patch, read |
| [dimension](resources/dimension.md) | 11 | CRUD + dimension values |
| [link](resources/link.md) | 22 | links, link actions, link specifications |
| [namespace](resources/namespace.md) | 4 | create, list, read, update |
| [parameter](resources/parameter.md) | 12 | CRUD + values, versions |
| [provider](resources/provider.md) | 12 | CRUD + categories, specifications |
| [scope](resources/scope.md) | 22 | scopes, actions, dimensions, domains, types, specifications |
| [service](resources/service.md) | 31 | services, actions, specifications, workflows, service-action |
| [misc](resources/misc.md) | 50+ | action, agent, api-key, authz, entity-hook, log, metadata, notification, nrn, organization, release, runtime-configuration, template, token, user, version |

**241 commands across 30 resources** (discovered from np CLI v2.4.2).

## Installation

Guidance for the user; the agent cannot install anything.

### Linux / macOS

```bash
# Latest version
curl https://cli.nullplatform.com/install.sh | sh

# Specific version
curl https://cli.nullplatform.com/install.sh | VERSION=<n.n.n> sh

# Verify
np --version
```

### Windows

```powershell
# PowerShell (recommended)
Invoke-WebRequest -Uri https://cli.nullplatform.com/install.ps1 -OutFile install.ps1; .\install.ps1
```

```cmd
# Command Prompt
curl -o install.bat https://cli.nullplatform.com/install.bat
install.bat
```

After installation, restart the terminal so the PATH changes take effect.

## Authentication

Before running any command, the CLI must be authenticated. Two methods are supported:

### API key (recommended for CI/CD)

```bash
# Recommended: add to ~/.zshrc or ~/.bashrc for persistence
export NULLPLATFORM_API_KEY='your_api_key_here'

# Or pass as a flag per command
np [command] --api-key your_api_key
```

Generate API keys in the nullplatform UI under Settings → API Keys.

### Access token (personal use)

```bash
# As an environment variable
export NP_TOKEN='your_access_token'

# Or pass as a flag per command
np [command] --access-token your_access_token
```

To get your personal access token: log in to nullplatform → click your user avatar (top-right) → **Copy personal access token**.

## Command Syntax

```
np <resource> <action> [--flag value] [--flag value]
```

Resources map to API path segments. Actions map to HTTP methods:

| Action | HTTP method | Notes |
|--------|-------------|-------|
| `list` | GET (collection) | |
| `read` | GET (single item) | Usually requires `--id` |
| `create` | POST | |
| `update` | PATCH/PUT | |
| `delete` | DELETE | |
| `push` | POST | Asset deployment |
| `start` | POST | Build trigger |

## Useful Flags (available on all commands)

| Flag | Description |
|------|-------------|
| `--api-key` | API key for authentication |
| `--access-token` | Access token for authentication |
| `--format json` | Output response as JSON |
| `--help` | Show available flags for a command |

## Unsupported Operations

These operations have no `np` CLI equivalent. Explain the limitation and give the MCP tool call when asked. Resource-specific unsupported operations are also listed in each resource file. Reads among them the agent can answer itself with `np_list` / `np_read` (e.g. `notification list` → `np_list {entity: "notification"}`); `np_describe {entity}` gives the exact parameters and body of the rest.

| Operation | Notes |
|-----------|-------|
| `action-context generate` | Use `np_create {entity: "action_context", body}` |
| `application delete` | No CLI command and no MCP tool: do it from the nullplatform UI |
| `approval approve` | Use `np_create {entity: "approval/approve", id, filters: {token}, body}` (`token` comes in the approval notification) |
| `approval deny` | Use `np_create {entity: "approval/deny", id, filters: {token}, body}` (`token` comes in the approval notification) |
| `asset patch` | Use `np_patch {entity: "asset", id, body}` |
| `asset replace` | Use `np_patch {entity: "asset", id, body}`: it merges (an asset has no replace operation) |
| `asset update` | Use `np_patch {entity: "asset", id, body}`: it merges (an asset has no replace operation) |
| `user grant bulk` | Use `np_create {entity: "user/grant", id, body}` |
| `user grant list` | Use `np_list {entity: "user/grant", params: {id}}` |
| `user grant update` | Use `np_update {entity: "user/grant", id, body}` (it replaces all the user's grants) |
| `authz user-role list` | Use `np_list {entity: "authz/user_role", filters: {user_id, nrn}}` |
| `metadata specification create` | Use `np_create {entity: "metadata/metadata_specification", body}` |
| `metadata specification delete` | Use `np_delete {entity: "metadata/metadata_specification", id}` |
| `metadata specification list` | Use `np_list {entity: "metadata/metadata_specification", filters}` |
| `metadata specification patch` | Use `np_patch {entity: "metadata/metadata_specification", id, body}` |
| `metadata specification read` | Use `np_read {entity: "metadata/metadata_specification", id}` |
| `metadata specification update` | Use `np_patch {entity: "metadata/metadata_specification", id, body}`: it merges (a metadata specification has no replace operation) |
| `metadata update` | Use `np_patch {entity: "metadata", params: {entity, id}, body}` |
| `namespace delete` | Use `np_delete {entity: "namespace", id}` |
| `notification list` | Use `np_list {entity: "notification"}` |
| `notification read` | Use `np_read {entity: "notification", id}` |
| `notification resend` | Use `np_create {entity: "notification/resend", id, body}` |
| `organization patch` | Use `np_patch {entity: "organization", id, body}` |
| `parameter patch` | Use `np_patch {entity: "parameter", id, body}` |
| `parameter value compare` | Use `np_read {entity: "parameter/value/compare", params: {parameterId, sourceValueId, targetValueId}}` |

## Gotchas

- **Comma-separated filter limits**: flags like `--namespace_id`, `--account_id`, and `--application_id` accept up to 10 comma-separated values. Exceeding this silently truncates — no error or warning. Batch in chunks of 10. The same limit applies to the `filters` of `np_list`.
- **Authentication variable**: the `np` CLI reads `NULLPLATFORM_API_KEY` as the primary variable. `NP_API_KEY` and `NP_TOKEN` are supported as fallbacks. When generating scripts for users, always use `NULLPLATFORM_API_KEY`.
- **Flags are resource-specific**: do not assume a flag from one resource works in another. Check the resource file. Flags missing from it cannot be confirmed here (`needs CLI: np <resource> <action> --help`): tell the user to run that.

## Efficient Search Strategies

When searching for resources across a broad scope (e.g., "find all apps with links in this account"), use higher-level NRNs with `--show_descendants` instead of iterating through each child entity individually.

**Pattern: Account-level or namespace-level search**

```bash
# Instead of iterating 100+ namespaces one by one:
#   for ns in $NAMESPACES; do np link list --nrn "...namespace=$ns" ...; done

# Use a single call at the account level:
np link list \
  --nrn "organization=<org_id>:account=<account_id>" \
  --show_descendants \
  --limit 200 \
  --format json
```

For the agent's own read: `np_list {entity: "link", filters: {nrn: "organization=<org_id>:account=<account_id>", show_descendants: true, limit: 200}}`. This returns all links across all namespaces and applications in the account in one request. Group the results by `entity_nrn` to identify which application each link belongs to.

> This strategy works with any command that supports `--nrn` and `--show_descendants`. Check first: in the public API, `deployment` list has no `nrn` filter (it takes `application_id` / `scope_id`), so `np_list {entity: "deployment"}` cannot use it even where the CLI resource file shows `--nrn`.

## Dynamic OpenAPI Commands

The CLI dynamically generates additional commands from OpenAPI specs embedded in the binary. These cover:

- `api-spec.yml` — core entities (applications, scopes, releases, deployments)
- `approval.yml` — approval workflows
- `authentication.yml` — API keys and tokens
- `authorization.yml` — user roles and grants
- `controlplane.yml` — deployments, releases, scopes
- `entity-hooks.yml` — entity hooks
- `notifications.yml` — notifications (mostly unsupported — see above)
- `parameters.yml` — parameter management
- `scope.yml` — scope management
- `services-api.yml` — service management
- `users.yml` — user management

For dynamic commands, the user can run `np --help` or `np <resource> --help` to discover available subcommands (`needs CLI`: the agent cannot). Meanwhile `np_describe {query}` shows whether the API has the operation.
