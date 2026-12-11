# Wizard Flow

The wizard asks the user in 5 batches, in the chat (there is no question widget). Max 4 questions per batch; list the options for the single/multi-select ones. After each batch, **always** update the state block (see `docs/state-file-template.md`).

## Batch 1 — Identity

| # | Question | Header | Type | Options |
|---|----------|--------|------|---------|
| 1 | "Agent name? (kebab-case slug, e.g. `vuln-scanner`, `cost-rightsizer`)" | Agent name | open text (single) | — |
| 2 | "What type of agent?" | Agent type | single | `Detector only` / `Executor only` / `Both (Recommended)` / `Reconciler-only` |
| 3 | "What problem does it detect or solve? (1-2 lines)" | Problem | open text (single) | — |
| 4 | "Functional domain?" | Domain | single | `Security` / `Cost optimization` / `Performance` / `Reliability` / `Compliance` / `Technical debt` |

**Post-batch validation**:
- The name must be kebab-case (`[a-z][a-z0-9-]*`). If not, ask again.
- Ask whether `.claude/skills/np-governance-agent-<name>/` already exists in the user's project (`needs CLI: local files`, it cannot be checked here). If it does, offer overwrite or another name.

**State update**: `## Identity` (name, type, problem, domain).

## Batch 2 — Category

| # | Question | Header | Type | Options |
|---|----------|--------|------|---------|
| 1 | "Create a new category or use an existing one?" | Category strategy | single | `Create new (Recommended)` / `Use existing by slug` |
| 2 | "Category slug (e.g. `security-vulnerability`, `cost-optimization`)" | Category slug | open text (single) | — |
| 3 | "Value unit symbol (`$`, `R`, `ms`, `%`, `h`)" | Unit symbol | open text (single) | — |
| 4 | "Category deferral limits (multi-select)" | Category config | multiSelect | `max_deferral_days=90` / `max_deferral_count=3` / `No limits` |

> **Category config**: the only config a category accepts is `max_deferral_days` and `max_deferral_count` (the schema has `additionalProperties: false`; any other key gives 400 on create). Whether a `defer`/`reject`/`resolve` needs approval is **not** configured here: the platform's approvals service policy decides it. Do not offer `requires_verification` / `requires_approval_to_*` as options.

**State update**: `## Category`. Save `create-new` or `use-existing` from Q1.

If Q1 = `use-existing`, generate a `setup_category.sh` that only searches (does not create). If `create-new`, the script goes through `ensure_category.sh` with all the data. To help the user pick an existing slug, see "Optional live checks" in `SKILL.md`.

## Batch 3 — Idempotency and metadata

| # | Question | Header | Type | Options |
|---|----------|--------|------|---------|
| 1 | "Which `metadata` field uniquely identifies a problem? (e.g. `cve_id`, `resource_arn`, `trace_id`)" | Idempotency key | open text (single) | — |
| 2 | "Other `metadata` fields that matter for technical context? (CSV, e.g. `cvss_score,severity,package`)" | Other metadata | open text (single) | — |
| 3 | "Which `user_metadata` should the user be able to configure? (CSV, scalars or arrays of scalars, e.g. `target_branch,auto_merge,reviewer`)" | User metadata | open text (single) | — |
| 4 | "Include `user_metadata_config` so the UI renders forms with labels?" | UM config | single | `Yes (Recommended)` / `No` |

**Critical validation (Q1)**: the `metadata_match_key` is mandatory. If empty, ask again: without an idempotency key the wizard cannot continue.

**State update**: `## Idempotency & metadata`.

## Batch 4 — Execution (only if type = Executor only or Both)

If type = `Detector only` or `Reconciler-only`, **skip this batch**.

| # | Question | Header | Type | Options |
|---|----------|--------|------|---------|
| 1 | "Executor owner tag (e.g. `executor:pr-creator`, `executor:terraform-applier`)" | Owner | open text (single) | — |
| 2 | "Which `action_type`s does it execute? (CSV, e.g. `dependency_upgrade,config_change`)" | Action types | open text (single) | — |
| 3 | "Retry policy for failed suggestions" | Retry policy | single | `No retries` / `Max 3 attempts (Recommended)` / `Custom (max 5)` |
| 4 | "Respect hold/abort instructions in human comments?" | Respect hold | single | `Yes (Recommended)` / `No` |

**State update**: `## Execution`.

## Batch 5 — Frequency and NRN scope

| # | Question | Header | Type | Options |
|---|----------|--------|------|---------|
| 1 | "How often will the agent run?" | Frequency | single | `On-demand` / `Cron (user-scheduled)` / `Event-driven (webhook)` / `Multiple` |
| 2 | "Default NRN scope (can be dynamic)" | Default NRN | open text (single) | — |
| 3 | "Register the category automatically on the first run?" | Auto-register category | single | `Yes (Recommended)` / `No` |
| 4 | "Slug in `created_by` (how the agent shows up in the items it creates)" | Created-by tag | open text (single) | — (default: `agent:<name>`) |

The agent runs on the user's machine or scheduler, not here: for `Cron` and `Event-driven`, the scheduling itself is `needs CLI: cron / a local process`; the generated `run_once.sh` is what they schedule.

**State update**: `## Frequency & scope`.

## Confirmation

Before generating, show the user the full state block and ask:

```
Question: "Confirm generation of agent <name>?"
Options: ["Yes, generate now", "Edit batch X", "Cancel"]
```

If confirmed:

1. Read `docs/generation-recipes.md` and produce each file of the new skill, substituting the `<<...>>` placeholders with the state values. Adapt content where useful (e.g. expand `Action types: foo,bar` into real `case foo)` / `case bar)` branches in `execute.sh`). Return each as a fenced block headed by its path under `.claude/skills/np-governance-agent-<name>/`: the user saves them.
2. **Do not forget `scripts/_lib.sh`**: every other script sources it to discover `np-governance-action-items` at runtime.
3. Tell the user to run `chmod +x .claude/skills/np-governance-agent-<name>/scripts/*.sh` (`needs CLI: chmod`).
4. Review the content against `docs/post-generation-checks.md`.

Do **not** modify `bundles.json` or `permissions/permissions.json` of the plugin repo.

## Resume protocol

If the user pastes a state block with `phase != complete`:

```
Question: "Found a wizard in progress for `<name>` (phase: <phase>). What do you want to do?"
Options:
  - "Resume from <next batch>"
  - "Restart from scratch"
  - "Cancel"
```

If resume, read the state, identify the completed batches and start from the next one.
