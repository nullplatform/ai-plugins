# Post-Generation Checks

The original runs `validate_generated.sh` (with `shellcheck`) on the files it wrote. Here nothing is written to disk and no script can run (`needs CLI: shellcheck, chmod, local files`), so **you review the generated content yourself** against the checklist below, before handing it to the user. If everything passes, set **Current phase** to `complete`; otherwise leave it at `validation` with the list of issues.

The user can run the original `validate_generated.sh <skill-dir> --state-file <path>` from the `np-governance-agent-builder` skill of the installed plugin after saving the files.

## Checklist

| # | Check | Failure mode |
|---|-------|--------------|
| 1 | `SKILL.md` has frontmatter with `name:` and `description:` | Fail |
| 2 | `SKILL.md` `name:` matches `np-governance-agent-<slug>` | Fail |
| 3 | Every script in `scripts/` starts with a shebang ending in `bash` | Fail |
| 4 | Every script is executable | Tell the user to run `chmod +x .claude/skills/np-governance-agent-<slug>/scripts/*.sh` |
| 5 | Scripts are shellcheck-clean | Cannot run here: read the scripts for quoting and `set -e` mistakes; tell the user to run `shellcheck -x` |
| 6 | The skill target is under `.claude/skills/` (not inside the plugin repo) | Warning |
| 7 | `scripts/_lib.sh` exists (discovery helper) | Warning: without it the agent cannot find `np-governance-action-items` at runtime |
| 8 | No generated script contains a direct `curl` (comments aside) | Fail |
| 9 | `user_metadata` holds scalars or arrays of scalars, no nested objects | Warning |
| 10 | `detect.sh` (if any) calls `search_action_items_by_metadata.sh` or `reconcile_action_items.sh` before `create_action_item.sh` | Warning: forces idempotency |
| 11 | The state block is complete (no `<pending>` left in the sections that apply) | Fail |
| 12 | **Current phase** moves to `complete` when all checks pass | Set it |

The plugin repo's `bundles.json` and `permissions.json` are not checked: the generated agent lives in the user's project.

## When to run

1. By the wizard as its last step, after producing the agent files.
2. By the user, on their machine, after editing the generated agent (original script).

## On failure

1. Print the issues.
2. Leave the state block at `phase: validation` (not `complete`).
3. Offer the user:
   - "Try to auto-fix what I can and re-review" (regenerate the affected files)
   - "Show me the failing files"
   - "Discard the generation" (the user deletes `.claude/skills/np-governance-agent-<name>/`; nothing was written by this server)
   - "Leave as-is, I'll fix manually"

The `validation` phase allows re-reviews without re-running the whole wizard.
