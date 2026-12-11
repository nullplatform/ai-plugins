---
name: np-rules
description: Shared rule and reference files that other nullplatform skills point to (`rules/`, `references/`). This skill is a dependency container, not a user-facing skill. Do not invoke directly from user intent.
mcp:
  status: partial
  ported_from: 13196ba
  needs_cli:
    - "kubectl, cloud CLIs (aws, gcloud, az, oci), helm: the IaC rule's read-only checks and the identity verification run outside this server"
    - "tofu/terraform plan and apply, reading TF state: local by nature"
    - "gh api to list a repo's contents (verifying requirements module paths)"
    - "curl of the docs inventory pages (sample-services.md, sample-scopes.md): no URL-fetch tool"
    - "resolve-worker-package.sh (worker image env + spec at tag) and git ls-remote --tags (latest release)"
  drop: []
---

# np-rules — Shared Rule and Reference Files

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

This skill is a **dependency container**. It holds content that applies across several nullplatform skills, so the text lives in one place and consumer skills point to it.

Two kinds of shared file:

- **`rules/`**: normative blocks a consumer applies as one of its critical rules.
- **`references/`**: lookup data a consumer reads while generating code.

## Available shared files

| File | Consumers | Purpose |
|------|-----------|---------|
| `rules/iac-rule.md` | `np-infrastructure-wizard`, `np-setup-orchestrator`, `np-nullplatform-wizard`, `np-nullplatform-bindings-wizard`, `np-scope-craft`, `np-service-craft`, `np-service-creator` | "Infrastructure changes only via IaC": forbids cloud / TF-modeled entity mutation outside Terraform code; lists allowed read-only operations; defines the carve-out for workflow-managed entities (scopes, deployments, parameters, etc.). |
| `rules/ask-dont-infer-rule.md` | skills that target an organization, cloud account or domain | Identity and scope come from the user, never from state found on the machine; a local check may only verify what the user said. |
| `references/scopes-services-catalog.md` | `np-infrastructure-wizard`, `np-nullplatform-wizard`, `np-nullplatform-bindings-wizard`; `np-service-guide`, `np-service-craft`, `np-scope-guide`, `np-scope-craft` | How to read the scope/service **inventory** from the public docs pages (`docs.nullplatform.com/docs/services/sample-services.md` for services, `…/docs/agent-backed-scopes/sample-scopes.md` for scopes), plus the verified **wiring data** (`service_path`, requirements module paths, IAM selectors) the three setup layers derive from. Refs are resolved at use, not stored. |

## How to consume a shared file from another skill

Read it with `np_skill_read {name: "np-rules", path: "rules/iac-rule.md"}` (or `references/scopes-services-catalog.md`, `rules/ask-dont-infer-rule.md`). Each file starts with its own heading (`### Rule: ...` / `### Reference: ...`). A rule that gates a consumer's behavior is read at the start of the run; a catalog is read when the consumer reaches the step that needs it.

## Not triggered directly

`np-rules` is not meant to be triggered by user intent. It is read when a consumer skill points to one of its files.
