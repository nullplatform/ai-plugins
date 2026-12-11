# State File

The state is the **single source of truth** of the wizard. Here it lives in the conversation as a markdown block: create it when the slug is confirmed, rewrite it after every batch, and show it to the user at the confirmation step and in the final output. The user may save it as `.claude/state/agent-<slug>.md` in their project (`needs CLI: local files`, this server writes nothing) and paste it back in a later session to resume.

## Naming

`agent-<slug>.md` where `<slug>` is the kebab-case agent name (without the `np-governance-agent-` prefix). Example: for `vuln-scanner`, `.claude/state/agent-vuln-scanner.md`.

## Initial state (use verbatim at wizard start)

Substitute `<<SLUG>>` with the agent slug and `<<TIMESTAMP>>` with the current ISO8601 UTC timestamp:

```markdown
# Agent wizard state: <<SLUG>>

**Created at**: <<TIMESTAMP>>
**Current phase**: identity

This block is managed by `np-governance-agent-builder`. The wizard updates it
after each batch of questions. It is the source of truth that survives
context compaction.

## Identity

- Agent slug: <<SLUG>>
- Agent type: <pending>
- Problem: <pending>
- Domain: <pending>

## Category

- Strategy: <pending>
- Slug: <pending>
- Name: <pending>
- Description: <pending>
- Color: <pending>
- Icon: <pending>
- Unit name: <pending>
- Unit symbol: <pending>
- Config flags: <pending>

## Idempotency & metadata

- Primary metadata key: <pending>
- Other metadata keys: <pending>
- User metadata keys (scalars only): <pending>
- Include user_metadata_config: <pending>

## Execution (executor / both only)

- Owner tag: <pending>
- Action types: <pending>
- Retry policy: <pending>
- Respects hold/abort comments: <pending>

## Frequency & scope

- Frequency: <pending>
- Default NRN: <pending>
- Auto-register category on first run: <pending>
- Created-by tag: agent:<<SLUG>>

## Generated artifacts

(populated after generating the agent files; expected target:
`.claude/skills/np-governance-agent-<<SLUG>>/`)

## Validation

(populated by the review against post-generation-checks.md)
```

After each batch, replace the `<pending>` placeholders with the user's answers and advance `**Current phase**:` through: `identity → category → idempotency → execution → frequency → generation → validation → complete`.

## Phase progression

| Phase | What it means |
|-------|---------------|
| `identity` | Wizard just started, Batch 1 pending |
| `category` | Batch 1 done, Batch 2 pending |
| `idempotency` | Batch 2 done, Batch 3 pending |
| `execution` | Batch 3 done, Batch 4 pending (skip if type is detector/reconciler only) |
| `frequency` | Batch 4 done (or skipped), Batch 5 pending |
| `generation` | All batches done, producing agent files |
| `validation` | Files produced, reviewing them against the checks |
| `complete` | All checks passed, agent ready to save and use |

## Resume detection

There is no `.claude/state/` to scan. When the user pastes a state block:

1. Parse `**Current phase**:` from the header.
2. If `phase == complete`, it is a previously generated agent: ignore it unless the user wants to regenerate.
3. If `phase != complete`, ask: "Resume from `<phase>`" / "Restart from scratch" / "Cancel".

If the user picks Resume, read all filled-in sections and re-enter the wizard at the batch matching the current phase.

## Fully populated example (for reference)

A complete state block after a successful wizard for a `vuln-scanner` agent:

```markdown
# Agent wizard state: vuln-scanner

**Created at**: 2026-04-08T17:00:00Z
**Current phase**: complete

## Identity

- Agent slug: vuln-scanner
- Agent type: both
- Problem: Detect open CVEs in deployed services and create PRs that bump to fixed versions
- Domain: Security

## Category

- Strategy: create-new
- Slug: security-vulnerability
- Name: Security Vulnerability
- Description: Open CVEs in deployed services
- Color: #DC2626
- Icon: shield
- Unit name: Risk Score
- Unit symbol: R
- Config: max_deferral_days=90, max_deferral_count=3

## Idempotency & metadata

- Primary metadata key: cve_id
- Other metadata keys: cvss_score, severity, affected_package, current_version, fixed_version
- User metadata keys (scalars only): target_branch, auto_merge, reviewer
- Include user_metadata_config: yes

## Execution (executor / both only)

- Owner tag: executor:pr-creator
- Action types: dependency_upgrade, config_change
- Retry policy: max 3 attempts
- Respects hold/abort comments: yes

## Frequency & scope

- Frequency: cron (daily)
- Default NRN: organization=1
- Auto-register category on first run: yes
- Created-by tag: agent:vuln-scanner

## Generated artifacts

- Skill path: .claude/skills/np-governance-agent-vuln-scanner/
- Files created:
  - [x] SKILL.md
  - [x] docs/overview.md
  - [x] docs/detect.md
  - [x] docs/execute.md
  - [x] scripts/_lib.sh
  - [x] scripts/setup_category.sh
  - [x] scripts/detect.sh
  - [x] scripts/execute.sh
  - [x] scripts/run_once.sh

## Validation

- [x] SKILL.md has valid frontmatter (name + description)
- [x] All scripts have shebang
- [x] scripts/_lib.sh exists
- [x] No curl direct invocation
- [x] user_metadata contains only scalars or arrays of scalars
- [x] detect.sh calls reconcile_action_items.sh
```
