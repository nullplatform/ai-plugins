---
name: np-agent-local-setup
description: This skill should be used when the user asks to "run agent locally", "setup local agent", "install np-agent", "test service locally", "start local agent", "configure local testing environment", or needs to set up a nullplatform controlplane agent on their machine for local development and testing of services or scopes.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "install and run np-agent (which, curl installer, daemon process)"
    - "read local environment (NP_API_KEY, AWS_* variables)"
    - "create the ~/.np symlink and the scripts/start-agent.sh file in the repo, chmod, ls"
    - "check that port 8181 is free (lsof)"
    - "read /tmp/np-agent.log (tail)"
    - "read the git remote to derive org/repo"
    - "stop the agent (kill / Ctrl+C)"
  drop: []
---

# np-agent-local-setup

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Setup and execution of the nullplatform agent in local mode for iterative development and testing of services and scopes.

**This MCP session has no shell.** The agent runs on the user's machine, so every local step below is something the user runs; you give them the exact commands and file contents, and use the platform tools to verify from the outside. Steps that need the user's machine are marked `needs CLI:`.

## Objective

The result of this skill is **an agent running locally and verified**: connected to the platform, responding to pings, and ready to receive notifications from services/scopes.

## When to Use

- Before testing a new service or scope locally
- When an iterative testing environment is needed (edit script -> trigger -> see logs -> fix -> retry)
- As a prerequisite for `/np-service-craft test`, `/np-scope-craft`, or any flow that needs local agent execution

## Two execution models: know which one you are testing

The agent can reach a service's code two ways, and this skill's workflow serves the first:

| | Legacy: command-executor | Current: worker-orchestrator |
|---|---|---|
| How code arrives | agent clones git repos into a basepath | agent starts a worker pod from the package's OCI image |
| Configured by | `-command-executor-git-command-repos` / `agent_repo` | `worker_orchestrated_packages` + `worker.allowedRegistries` |
| Code location | `~/.np/<org>/<repo>/services/<svc>/` | a fixed path inside the image |
| Local testing | **the flow below**: symlink the repo into `~/.np/` | build and run the image (needs CLI: docker/image build) |

The `~/.np/` symlink workflow below applies to **legacy services and scopes**, which still
work and are still the fastest local iteration loop: edit a script, trigger, read logs, fix,
retry, with no image rebuild in between.

For a service already published as a package, that loop does not apply: the worker runs what
is baked into the image, so an edit on disk changes nothing until you rebuild. Iterate on the
scripts locally with this flow first, then package once the behaviour is right.

> **Gap worth naming**: the `worker.backend` value (`kubernetes` by default) passes straight
> through to the nullplatform-agent chart, and the tofu module does not enumerate which
> backends exist. Whether a host-local worker backend is available is a chart question this
> skill cannot answer from the module source: confirm with the agent team rather than
> assuming one exists.

Package model: `np_skill_read {name: "np-service-creator", path: "docs/packaged-service.md"}`

## Critical Rules

1. **NEVER run the agent in Docker for local testing**: run it directly on the host
2. **The agent MUST be running BEFORE creating entities** (scopes, services, deployments): if it's not running, notifications don't arrive
3. **NEVER log the API Key in plain text**: use `$NP_API_KEY` in logs and documentation
4. **Confirm with the user before starting the agent**: show the complete command

## Operational Workflow

Walk the user through each step. The workflow ends when the agent is running and verified.

Start with `np_auth_status` to confirm which organization this session is bound to; the agent's API key must belong to that same organization.

### Step 0: Verify installation

needs CLI: run on the user's machine. Ask the user to run:

```bash
which np-agent && np-agent version
```

If not installed, ask for confirmation and have them install with:

```bash
curl https://cli.nullplatform.com/agent/install.sh | bash
```

It installs to `~/.local/bin/np-agent`. Verify that `~/.local/bin` is in the PATH.

### Step 1: API Key

needs CLI: checking the user's environment. Ask the user whether `NP_API_KEY` is already exported in their terminal (`echo "NP_API_KEY: ${NP_API_KEY:-(not set)}"`, without pasting the value).

If not set, ask the user to:

1. **Create the API Key in the UI**: Go to nullplatform UI → Settings → API Keys → Create
2. **Export it in their terminal** (preferably rather than pasting it in the chat)

The key format is `base64.base64` (two segments separated by a dot).

To see which keys exist, `np_list {entity: "api_key"}` (the secret is not returned). Creating one through `np_create {entity: "api_key", body}` goes through only if this connection's token allows it and would put the secret in this conversation: confirm with the user first, and prefer the UI.

### Step 2: Prepare the repo in ~/.np/

The agent looks for scripts in `~/.np/` (default basepath). needs CLI: git remote and filesystem. Ask the user for the org and repo (from `git remote get-url origin`, which is `https://<host>/<org>/<repo>`; fall back to the directory name) and have them run, from the repo root:

```bash
mkdir -p ~/.np/<org>
ln -sf $(pwd) ~/.np/<org>/<repo-name>
```

If the symlink already exists and points to the correct directory, don't recreate it. Verify:

```bash
ls -la ~/.np/<org>/<repo-name>/
```

**Alternatives** (ask if symlink doesn't apply):

- `-command-executor-command-folders /path/to/parent/folder`: adds search paths without symlinks
- `-command-executor-git-command-repos "https://TOKEN@github.com/org/repo.git#main"`: automatic clone (for CI, not dev)

### Step 3: Verify port 8181 is free

Port 8080 is commonly used by web servers, dev tools, and application frameworks (Spring Boot, Tomcat, webpack-dev-server). The agent defaults to 8080, but we use **8181** to avoid conflicts.

needs CLI: the user runs `lsof -i :8181`. If the port is occupied, ask them to free it before continuing.

### Step 4: Create startup script

needs CLI: writing a file in the repo. Return the content below for the user to save as `scripts/start-agent.sh`. If the file already exists, don't overwrite it (it may have user customizations). The script should:

- Validate that `NP_API_KEY` is set (exit 1 if not)
- Start np-agent with the correct flags
- Redirect output to `/tmp/np-agent.log` with `tee`

```bash
#!/bin/bash
set -euo pipefail

if [ -z "${NP_API_KEY:-}" ]; then
  echo "ERROR: NP_API_KEY is not set. Export it first:"
  echo "  export NP_API_KEY=\"your-api-key\""
  exit 1
fi

np-agent \
  -api-key "$NP_API_KEY" \
  -runtime host \
  -tags "environment:development" \
  -command-executor-env "NP_API_KEY=\"$NP_API_KEY\"" \
  -command-executor-debug \
  -webserver-enabled \
  -webserver-port 8181 \
  -log-level DEBUG \
  -log-pretty-print \
  2>&1 | tee /tmp/np-agent.log
```

The user makes it executable: `chmod +x scripts/start-agent.sh`

For scopes, add these additional flags to the script:

```bash
-tags "environment:development,cluster:local"
-command-executor-command-folders /path/to/parent/of/scope
```

### Step 5: Tell the user to start the agent

The agent is a daemon process that runs in a loop (WebSocket + heartbeat). It runs on the user's machine, never from this session.

Tell the user to open **another terminal** and run:

```bash
export NP_API_KEY="<their-api-key>"
./scripts/start-agent.sh
```

Explicitly say: "Run this in another terminal so it doesn't block this session. When you see `Successfully connected to command executor` in the logs, let me know."

Wait for the user to confirm it started before continuing.

### Step 6: Verify connection

Two checks:

1. Ask the user to paste the last lines of the log (`tail -20 /tmp/np-agent.log`, needs CLI). It should show:

```
INFO  Agent registered 200 OK
INFO  Agent id: <uuid>
INFO  Successfully connected to command executor
DEBUG Command <id> [ping] executed with response: map[pong:true status:ok ...]
```

2. From the platform side, `np_list {entity: "controlplane/agent", filters: {status: "active"}}` (optionally with `tags` or `nrn`). From the result, take the entry that matches the agent id and tags the user reports; if it is absent, the key belongs to another organization or the agent is not connected.

If pings respond OK, the agent is ready. Inform the user:
- Agent ID
- Organization ID
- Registered tags
- That the agent is ready to receive notifications

### Step 7: Guide the user to trigger the first action

**MANDATORY**: After confirming the agent is running, guide the user to create the entity and trigger the action. The agent receives notifications when actions are created through the platform (UI or API).

**Recommended: use the UI for the first trigger**: it handles the two-step flow (create entity + create action) transparently.

Tell the user:

> Your agent is running and ready. Now trigger the first action:
>
> **If testing a service:**
> 1. Go to the **Nullplatform UI** (https://app.nullplatform.com)
> 2. Navigate to your application → **Services** → **Add Service**
> 3. Select the service you registered (e.g., "AWS S3")
> 4. Fill in the attributes and create it
>
> **If testing a scope:**
> 1. Go to the **Nullplatform UI** (https://app.nullplatform.com)
> 2. Navigate to your application → **Create Scope**
> 3. Select the scope type and configure dimensions
>
> The platform will send a notification to the local agent, which will execute the workflow.
>
> Monitor the agent logs with: `tail -f /tmp/np-agent.log`
>
> When you see the agent executing scripts (build_context, do_tofu), let me know. I can help troubleshoot if anything fails.

**API alternative** (writes: these tools go through only if this connection's token allows them; confirm with the user first): creating via API requires two calls. First create the entity with `np_create {entity: "service", body}` or `np_create {entity: "scope", body}`, then create the action instance with `np_create {entity: "service/action", id: "<service-id>", body}` or `np_create {entity: "scope/action", id: "<scope-id>", body}`. Without the second call, the entity stays in `pending` and no notification reaches the agent. `np_describe {entity: "service/action", include_body_schema: true}` gives the body. See `np_skill_read {name: "np-developer-actions", path: "docs/services.md"}` for the full flow.

### Post-setup: Iterative testing cycle

Once the agent is running and an action has been triggered, the development cycle is:

```
1. Edit script/workflow
2. Trigger action (from UI, API, or resend notification for retesting)
3. View agent logs: tail -f /tmp/np-agent.log  (the user's terminal)
4. If it fails: fix -> resend notification (without recreating the resource)
5. Repeat until it works
```

To find the notification ID: `np_list {entity: "notification", filters: {nrn: "<nrn>"}}` (`nrn` is required; add `include_results: true` to see results). From the result, take the most recent entries.

To resend a notification without recreating the resource (write; needs this connection's token to allow it, confirm with the user first): `np_create {entity: "notification/resend", id: "<notification-id>", body: {}}`. See `np_skill_read {name: "np-notification-manager"}`.

## Flags Reference

Every `-command-executor-*` flag below belongs to the legacy model. They have no effect on
worker-orchestrated packages.

| Flag | Default | Usage |
|------|---------|-------|
| `-api-key` | `$NP_API_KEY` | Authentication (mandatory) |
| `-runtime` | - | `host` for local (mandatory) |
| `-tags` | - | Tags for matching with notification channels (`k:v,k2:v2`) |
| `-command-executor-basepath` | `~/.np` | Where to look for scripts |
| `-command-executor-command-folders` | - | Additional search folders |
| `-command-executor-debug` | `false` | Prints stdout of executed scripts |
| `-command-executor-env` | - | Env vars injected into scripts (`K=V,K2=V2`) |
| `-command-executor-git-command-repos` | - | **Legacy.** Repos to clone into basepath. The TF equivalent is the agent module's `agent_repo`, which its own docs describe as "empty when every scope uses worker_orchestrator instead" |
| `-command-executor-disable-known-commands-validate` | `false` | Disables path validation (security bypass) |
| `-log-level` | `ERROR` | `DEBUG`, `INFO`, `WARNING`, `ERROR` |
| `-log-pretty-print` | `false` | Colored logs |
| `-webserver-enabled` | `false` | Enables HTTP health check |
| `-webserver-port` | `8080` | Health check port. Use **8181** for local dev (8080 is often taken by IDEs) |
| `-heartbeat-interval` | `60` | Seconds between heartbeats |

**Note**: `np-agent` uses Go-style flags with **single dash** (`-api-key`), not double dash (`--api-key`). Both work but the canonical style is single dash.

## Gotcha: The agent inherits env vars from the shell

The agent passes **all** environment variables from the shell where it was started to the scripts it executes. If the shell has `AWS_PROFILE=something`, the scripts will use it even if `values.yaml` has a different profile configured.

Scripts (`build_context`) must explicitly override cloud provider variables when `values.yaml` has a value. The correct pattern is:

```bash
# values.yaml always wins (no -z check)
if [ -n "$PROFILE_FROM_VALUES" ]; then
  export AWS_PROFILE="$PROFILE_FROM_VALUES"
fi
```

If a script fails with "profile not found", the user verifies which env vars the agent inherits with `env | grep AWS` in the shell where it runs (needs CLI).

## Environment Variables

| Variable | Used by | Description |
|----------|---------|-------------|
| `NP_API_KEY` | np-agent | Agent authentication with the platform |
| `NULLPLATFORM_API_KEY` | np CLI | The `np` CLI expects this variable, NOT `NP_API_KEY` |
| `NP_ACTION_CONTEXT` | Notification payload | JSON with the action context (set by the platform) |

**Critical bridge**: The agent passes `NP_API_KEY` but the `np` CLI expects `NULLPLATFORM_API_KEY`. The service/scope entrypoint must do the bridge:

```bash
if [ -n "${NP_API_KEY:-}" ] && [ -z "${NULLPLATFORM_API_KEY:-}" ]; then
  export NULLPLATFORM_API_KEY="$NP_API_KEY"
fi
```

## Path Resolution

The agent resolves commands like this:

```
cmdline received: "org/repo/services/my-svc/entrypoint/entrypoint"
resolution:       basepath + cmdline = ~/.np/org/repo/services/my-svc/entrypoint/entrypoint
```

If the file is not found in any of the basepaths + command-folders, the agent returns: `"command not found in any allowed paths"`.

The user verifies the path exists (needs CLI):

```bash
ls -la ~/.np/<org>/<repo>/services/<service>/entrypoint/entrypoint
```

And has execute permissions:

```bash
chmod +x ~/.np/<org>/<repo>/services/<service>/entrypoint/entrypoint
```

Symlinks are valid but the target must resolve within the basepaths.

## Troubleshooting

| Problem | Cause | Solution |
|---------|-------|----------|
| FATAL "bind: address already in use" | Port occupied by another process (8080 is commonly used by IDEs/dev servers) | Use `-webserver-port 8181` or another free port |
| Agent prints help and exits | Missing `-runtime host` | Add the flag |
| "Malformed API key" | Key doesn't have `base64.base64` format | Verify the key in the UI |
| "command not found in any allowed paths" | Script not in basepath | Verify symlink/clone in `~/.np/` |
| "symlink points outside allowed paths" | Symlink target outside basepaths | Add folder with `-command-executor-command-folders` |
| Notification arrives but script doesn't run | Agent tags don't match the channel selector | Compare agent `-tags` with channel selector (`np_list {entity: "notification/channel", filters: {nrn: "<nrn>"}}`) |
| "please login first" | `NULLPLATFORM_API_KEY` not set | Add bridge NP_API_KEY -> NULLPLATFORM_API_KEY in entrypoint |
| Entrypoint fails silently (exit 1, no output) | Relative `SERVICE_PATH` doesn't resolve | Resolve absolute path in the entrypoint (see np-service-craft docs/troubleshooting.md) |
| WebSocket disconnects | Network, expired token | The agent reconnects automatically (backoff 1s-20s) |
| Heartbeat 404 | Server evicted the agent | The agent re-registers automatically |
| Cloud credentials error when running tofu | No active cloud provider session | `aws sso login --profile <name>` or `az login` before starting the agent (user's terminal) |

## Stopping the agent

needs CLI: the user does it.

```bash
# If running in foreground: Ctrl+C
# If running in background:
kill $(pgrep np-agent)
```

The agent does cleanup on SIGINT/SIGTERM: marks itself as inactive in the API (check with `np_list {entity: "controlplane/agent", filters: {status: "inactive"}}`).
