#!/bin/bash
#
# list_runs.sh - List the approval requests that run in checklist mode
#
# Usage:
#   list_runs.sh --nrn <nrn> [--status <status>] [--limit <n>]
#
# GET /approval?mode=checklist. --nrn also matches the NRNs under it.
# --status is the request's status: pending | approved | auto_approved | denied |
# auto_denied | cancelled | expired.
# Each row carries `checklist`: run_id, aggregate_status, final_outcome, outcome_reason,
# waiting_on, items_summary and action_config. In a list,
# checklist.items_summary.first_pending_actionable_by_me is computed for the requester,
# not the reader; for the reader, use get_run.sh (items[].actionable_by_me).

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

NRN=""; STATUS=""; LIMIT=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --nrn) NRN="$2"; shift 2 ;;
        --status) STATUS="$2"; shift 2 ;;
        --limit) LIMIT="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg nrn "$NRN"
[ -n "$LIMIT" ] && require_int limit "$LIMIT"

QS="mode=checklist&nrn=$(urlencode "$NRN")"
[ -n "$STATUS" ] && QS="${QS}&status=$(urlencode "$STATUS")"
[ -n "$LIMIT" ]  && QS="${QS}&limit=${LIMIT}"

call_api GET "$(approval_path "")?${QS}"
