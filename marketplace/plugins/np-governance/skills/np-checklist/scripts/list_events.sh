#!/bin/bash
#
# list_events.sh - Event trail of a checklist run, oldest first
#
# Usage:
#   list_events.sh --approval-id <id> [--types <t1,t2,...>] [--limit <n>] [--after-sequence <n>]
#
# GET /approval/{id}/checklist/events. Prints {checklist_run_id, results[], limit}; each
# event has sequence_number, event_type, occurred_at, actor and payload.
# --limit sets the page size; the response echoes the limit applied. To read the next
# page, pass the last sequence_number received as --after-sequence.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

APPROVAL_ID=""; TYPES=""; LIMIT=""; AFTER_SEQUENCE=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --approval-id) APPROVAL_ID="$2"; shift 2 ;;
        --types) TYPES="$2"; shift 2 ;;
        --limit) LIMIT="$2"; shift 2 ;;
        --after-sequence) AFTER_SEQUENCE="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg approval-id "$APPROVAL_ID"
[ -n "$LIMIT" ] && require_int limit "$LIMIT"
[ -n "$AFTER_SEQUENCE" ] && require_int after-sequence "$AFTER_SEQUENCE"

QS=""
[ -n "$TYPES" ]          && QS="${QS}&types=$(urlencode "$TYPES")"
[ -n "$LIMIT" ]          && QS="${QS}&limit=${LIMIT}"
[ -n "$AFTER_SEQUENCE" ] && QS="${QS}&after_sequence=${AFTER_SEQUENCE}"
QS="${QS:1}"

ENDPOINT="$(approval_path "$(urlencode "$APPROVAL_ID")/checklist/events")"
[ -n "$QS" ] && ENDPOINT="${ENDPOINT}?${QS}"

call_api GET "$ENDPOINT"
