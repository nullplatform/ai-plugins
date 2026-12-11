#!/bin/bash
#
# get_run.sh - Read the checklist run of an approval request
#
# Usage:
#   get_run.sh --approval-id <approval_request_id>
#
# GET /approval/{id}/checklist. Returns the run: aggregate_status, final_outcome,
# outcome_reason, waiting_on, items[] (status, message and `state`, with state.details, per
# item; actionable_by_me for the caller on manual items), items_summary, action_config, execution,
# available_actions, specification_snapshot, context_snapshot, started_at, resolved_at.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

APPROVAL_ID=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --approval-id) APPROVAL_ID="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg approval-id "$APPROVAL_ID"

call_api GET "$(approval_path "$(urlencode "$APPROVAL_ID")/checklist")"
