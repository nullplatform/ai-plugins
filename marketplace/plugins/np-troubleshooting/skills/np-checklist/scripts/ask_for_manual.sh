#!/bin/bash
#
# ask_for_manual.sh - Hand a checklist-mode approval to its human reviewers
#
# Usage:
#   ask_for_manual.sh --approval-id <id> [--reason <text>]
#
# POST /approval/{id}/checklist/ask-for-manual with {reason?}. All three must hold:
#   1. The run is still evaluating, or it resolved with final_outcome fail and was not
#      already routed (the resumable fail).
#   2. The approval request is still pending.
#   3. The action's on_checklist_fail is not `deny`. For a deployment group's composite
#      run, the effective fail path across its entries applies.
# Caller: the requester, or a user allowed to make the request.
# Effect: the run resolves with outcome_reason `requested_manual_review` (the --reason
# text only reaches the messages of the items it cancels), and the reviewers are notified (best effort).
# Prefer fixing the cause and redeploying when the failed gates are actionable.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

APPROVAL_ID=""; REASON=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --approval-id) APPROVAL_ID="$2"; shift 2 ;;
        --reason) REASON="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg approval-id "$APPROVAL_ID"

DATA=$(jq -n \
    --arg reason "$REASON" \
    '{} | if $reason != "" then . + {reason: $reason} else . end')

call_api POST "$(approval_path "$(urlencode "$APPROVAL_ID")/checklist/ask-for-manual")" "$DATA"
