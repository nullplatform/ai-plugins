---
name: np-governance-agent-builder
description: Guided wizard to generate new Nullplatform Governance Action Item agents (detectors, executors, or both) for the user's project. Use when the user says "create a governance agent", "new action item agent", "build a detector for X", "generar executor", or invokes /np-governance-create-action-item-agent.
mcp:
  status: partial
  ported_from: a9155da
  needs_cli:
    - "writing the generated agent (SKILL.md, docs, scripts) into the user's project: the agent returns each file's content and the user saves it"
    - "chmod +x, shellcheck and validate_generated.sh on the generated files: the agent reviews the content against docs/post-generation-checks.md instead"
    - "the wizard state file (.claude/state/agent-<slug>.md), resume detection and slug collision check against .claude/skills/: no local files; the state lives in the conversation"
    - "running the generated agent (scripts/run_once.sh): a local shell with the np-governance plugin installed"
  drop:
    - scripts/validate_generated.sh
---

# np-governance-agent-builder

> **How this skill runs.** Every nullplatform call here is a tool of the nullplatform MCP server (`np_list`, `np_read`, `np_lake_query`, …). If you do not have those tools, the server is not connected: stop, tell the user this skill needs the nullplatform MCP server of their organization, and send them to [Connect an AI assistant to nullplatform](https://docs.nullplatform.com/docs/mcp-server), which gives their organization's URL and the steps for their assistant. Continue once the tools are there. A step marked `needs CLI` is one those tools cannot do. If it gives a command and you have a shell, run it; otherwise tell the user what the step says to do and continue with what they send back.

Meta-skill that guides the user through creating a new governance agent (detector and/or executor) **for the user's project**. The generated agent is a project-local skill, `.claude/skills/np-governance-agent-<slug>/`, made of thin shell wrappers over the `np-governance-action-items` scripts of the installed `np-governance` plugin.

**This server has no shell and no file access.** The wizard runs in the conversation; at the end you return every file of the generated agent as a fenced block headed by its relative path, and the user saves them (`needs CLI: write files, chmod +x, run scripts`). There is no template engine: you take the recipes in `docs/generation-recipes.md` and substitute the `<<...>>` placeholders with the wizard answers, adapting content per agent (e.g. expand `Action types: foo,bar` into real `case` branches in `execute.sh`).

## Architecture

The generated agent, as the user will lay it out from their project root:

```
<user-project>/
└── .claude/
    └── skills/
        └── np-governance-agent-<slug>/
            ├── SKILL.md
            ├── docs/
            └── scripts/
                ├── _lib.sh             ← discovery helper
                ├── setup_category.sh
                ├── detect.sh
                ├── execute.sh
                └── run_once.sh
```

The agent is independent of the `np-claude-skills` repo: never suggest changing its `bundles.json` or `permissions/permissions.json`.

**Discovery problem**: the generated agent lives outside the plugin, so `${CLAUDE_PLUGIN_ROOT}` is not set when its scripts run. Each agent ships a `scripts/_lib.sh` that locates `np-governance-action-items/scripts` at runtime (`$NP_GOVERNANCE_AI_SCRIPTS`, then `$CLAUDE_PLUGIN_ROOT`, common `~/.claude/plugins/` paths, then `find`).

## Pre-flight (before the wizard)

1. **Auth**: `np_auth_status`. If it fails, the user must fix the session (API key or token) on the server side.
2. **Model knowledge**: read the concept docs below with `np_skill_read`. If `np_skill_read {name: "np-governance-action-items", path: "docs/concepts/model.md"}` fails, the `np-governance` skill set is not available: stop and say so.
3. **Resume**: the state lives in the conversation. If the user pastes a state file from an earlier run (`**Current phase**:` other than `complete`), offer to resume from it or restart; see `docs/state-file-template.md`.

## The state block

Once the user confirms the slug (kebab-case, `^[a-z][a-z0-9-]*$`; otherwise ask again), keep the state block of `docs/state-file-template.md` in the conversation, fill it after every batch and advance **Current phase**. Show it to the user at the confirmation step and in the final output so they can save it as `.claude/state/agent-<slug>.md` if they want resume across sessions. Collision with an existing `.claude/skills/np-governance-agent-<slug>/` cannot be checked here (`needs CLI: local files`): ask the user whether it exists.

## Knowledge base

Read with `np_skill_read {name: "np-governance-action-items", path: "<path>"}`:

- `docs/concepts/model.md`
- `docs/concepts/lifecycle.md`
- `docs/concepts/idempotency.md`
- `docs/concepts/reconciliation.md`
- `docs/concepts/suggestions.md`
- `docs/concepts/metadata-vs-user-metadata.md`
- `docs/concepts/categories.md`

## Documentation

Read with `np_skill_read {name: "np-governance-agent-builder", path: "<path>"}`:

- `docs/wizard-flow.md`
- `docs/state-file-template.md`
- `docs/generation-recipes.md`
- `docs/post-generation-checks.md`

## Workflow

```
1. Pre-flight (auth, model docs, optional pasted state)
   ↓
2. Ask for the slug if not given; validate kebab-case; ask about collision.
   ↓
3. Start the state block (Initial state block of docs/state-file-template.md).
   ↓
4. Ask the user in up to 5 batches (max 4 questions per batch), in the chat
   - Batch 1: Identity (name, type, problem, domain)
   - Batch 2: Category (existing or new, slug, unit symbol, config)
   - Batch 3: Idempotency (metadata key, other metadata, user_metadata)
   - Batch 4: Execution (only if executor/both: owner, action types, retry, hold)
   - Batch 5: Frequency + NRN scope
   After each batch, update the state block and advance **Current phase**.
   ↓
5. Show the state block, ask for confirmation.
   ↓
6. Following docs/generation-recipes.md, produce every file of the agent with
   the placeholders substituted. Return them as fenced blocks headed by path.
   ↓
7. Review the generated content against docs/post-generation-checks.md and
   report the result.
   ↓
8. Give the next steps (save the files, chmod +x, customize, test).
```

## Optional live checks (read-only)

These are not in the original wizard; use them only to help answer Batch 2 and 5:

- Existing categories for `Use existing by slug`: `np_list {entity: "action_item_category", filters: {nrn: "<nrn>"}}`; from the result, take the category whose `slug` matches.
- Whether the token can see the NRN the user proposes: `np_list {entity: "action_item", filters: {nrn: "<nrn>", limit: 1}}`.

Creating the category from here (`np_create {entity: "action_item_category", body: {...}}`) goes through only if this connection's token allows it and after confirming with the user; it replaces running `setup_category.sh` once. The generated agent still ships its own `setup_category.sh`.

## Critical Rules

1. **Ask, don't dump**: put each batch's questions to the user as a short numbered list with the options; max 4 questions per batch. Wait for the answers before the next batch.
2. **Force idempotency**: always ask the `metadata_match_key` (Batch 3, Q1). Without it, do not continue.
3. **`user_metadata` is scalars or arrays of scalars**: on receiving answers, reject nested objects.
4. **The generated agent does not reimplement logic**: only thin wrappers over the `np-governance-action-items` scripts, discovered at runtime through `_lib.sh`.
5. **Every generated agent brings its own `_lib.sh`**, sourced by `setup_category.sh`, `detect.sh` and `execute.sh`.
6. **Never touch `bundles.json` or `permissions/permissions.json`** of the plugin repo.
7. **State first**: every step reads the state block first. If it is missing, create it; if `phase != complete` and it came from an earlier session, ask whether to resume.
8. **No file is written here**: never claim a file was created. Say it was generated and the user has to save it.

## Output of the wizard

When the wizard completes, report something like:

```
Agent generated. Save these files under your project root:

📁 .claude/skills/np-governance-agent-<name>/
  - SKILL.md
  - docs/overview.md
  - docs/detect.md (if detector)
  - docs/execute.md (if executor)
  - scripts/_lib.sh        ← discovery helper
  - scripts/setup_category.sh (if detector)
  - scripts/detect.sh (if detector)
  - scripts/execute.sh (if executor)
  - scripts/run_once.sh

Review against post-generation-checks: <passed / issues>

Requirements:
  - The np-governance plugin must be installed (it provides the scripts the
    agent calls via _lib.sh discovery).
  - Or set NP_GOVERNANCE_AI_SCRIPTS=/abs/path/to/np-governance-action-items/scripts

Next steps (on your machine):
  1. chmod +x .claude/skills/np-governance-agent-<name>/scripts/*.sh
  2. Customize the SCAN section of detect.sh with your real detection logic
  3. Customize the ACTION HANDLERS of execute.sh with your action_type branches
  4. Test: ./.claude/skills/np-governance-agent-<name>/scripts/run_once.sh "organization=1"
  5. Commit: git add .claude/skills/np-governance-agent-<name>/
```

If the review finds issues, leave **Current phase** at `validation`, list them and offer to fix them in the regenerated content.
