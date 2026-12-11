# Starter workflows

Four templates to start from. Replace `WORKFLOW_ID` with the id and `WORKFLOW_NAME` with its
display name. Grammar: `docs/yaml-cheat.md`.

## hello-http

```yaml
id: WORKFLOW_ID
name: WORKFLOW_NAME
description: Single HTTP GET that logs the response status.

inputs:
  url:
    type: string
    default: "https://httpbin.org/get"

variables:
  statusCode:
    initialValue: 0

steps:
  - id: fetch
    type: module
    pluginType: http-request
    inputs:
      url: "${{ workflow.inputs.url }}"
      method: GET

  - id: log
    type: module
    pluginType: log
    inputs:
      message: "Fetched ${{ workflow.inputs.url }} -> ${{ steps.fetch.outputs.statusCode }}"
    dependsOn: [fetch]

outputs:
  statusCode: "${{ steps.fetch.outputs.statusCode }}"
```

## webhook-echo

```yaml
id: WORKFLOW_ID
name: WORKFLOW_NAME
description: Webhook that echoes the request body back through a log step.

triggers:
  - id: incoming
    type: trigger
    pluginType: webhook
    config:
      path: /WORKFLOW_ID
      method: POST

steps:
  - id: log-request
    type: module
    pluginType: log
    inputs:
      message: "Received body=${{ $item.body }} headers=${{ $item.headers }}"
    dependsOn: [incoming]
```

## signal-wait

```yaml
id: WORKFLOW_ID
name: WORKFLOW_NAME
description: Pause on a signal and continue when an external system sends it.

steps:
  - id: log-start
    type: module
    pluginType: log
    inputs:
      message: "Workflow started, waiting for signal."

  - id: wait
    type: module
    pluginType: signal-wait
    config:
      channel: approval
      timeoutMs: 3600000
    dependsOn: [log-start]

  - id: log-resume
    type: module
    pluginType: log
    inputs:
      message: "Signal received: ${{ steps.wait.outputs.payload }}"
    dependsOn: [wait]
```

## claude-agent

```yaml
id: WORKFLOW_ID
name: WORKFLOW_NAME
description: Run a Claude agent step on a prompt.

inputs:
  task:
    type: string
    default: "Summarize the current deployment status in one sentence."

steps:
  - id: start
    type: trigger
    pluginType: manual

  - id: agent
    type: module
    # `claude-code-agent` is the Claude agent plugin. Availability is
    # per-deployment — run `/np-workflow plugin claude-code-agent` to confirm it
    # exists and to see the live config schema (required vs optional fields).
    pluginType: claude-code-agent
    config:
      model: claude-sonnet-4-5          # dropdown in the UI; free text also OK
      systemPrompt: "You are a concise nullplatform assistant."
      userPrompt: "${{ workflow.inputs.task }}"
      # --- optional (see `plugin describe` for the full list) ---
      # nullplatform skills, if the deployment ships them:
      # skillsEnabled: [np-developer, np-governance]
      # external MCP servers:
      # mcpServersEnabled: [github]
      # credentials handed to the agent's tools (resolved per-step; never logged):
      # env:
      #   NP_TOKEN: "${{ secrets.np_token }}"
      #   GITHUB_TOKEN: "${{ secrets.github_pat }}"
      # structured output — omit to get the plain text reply under `result`:
      # outputSchema:
      #   type: object
      #   properties:
      #     summary: { type: string }
      #   required: [summary]
    dependsOn: [start]

  - id: log
    type: module
    pluginType: log
    inputs:
      message: "Agent said: ${{ steps.agent.outputs.result }}"
    dependsOn: [agent]

outputs:
  result: "${{ steps.agent.outputs.result }}"
```
