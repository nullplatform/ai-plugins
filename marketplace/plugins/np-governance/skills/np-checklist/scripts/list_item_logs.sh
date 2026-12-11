#!/bin/bash
#
# list_item_logs.sh - Logs of one item of a checklist run, oldest first
#
# Usage:
#   list_item_logs.sh --approval-id <id> --item-id <item_id> [--level <lvl>] [--limit <n>]
#
# GET /approval/{id}/checklist/items/{itemId}/logs. Each log has id, item_id, occurred_at,
# level (debug|info|warn|error), message and details. Take --item-id from items[].id
# of the run read. On a deployment group's composite run it is the composite id, and an
# id the run does not have is an error; on any other run it answers an empty list.
# --limit sets the page size; the response echoes the limit applied.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

APPROVAL_ID=""; ITEM_ID=""; LEVEL=""; LIMIT=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --approval-id) APPROVAL_ID="$2"; shift 2 ;;
        --item-id) ITEM_ID="$2"; shift 2 ;;
        --level) LEVEL="$2"; shift 2 ;;
        --limit) LIMIT="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg approval-id "$APPROVAL_ID"
require_arg item-id "$ITEM_ID"
[ -n "$LIMIT" ] && require_int limit "$LIMIT"

QS=""
[ -n "$LEVEL" ] && QS="${QS}&level=$(urlencode "$LEVEL")"
[ -n "$LIMIT" ] && QS="${QS}&limit=${LIMIT}"
QS="${QS:1}"

ENDPOINT="$(approval_path "$(urlencode "$APPROVAL_ID")/checklist/items/$(urlencode "$ITEM_ID")/logs")"
[ -n "$QS" ] && ENDPOINT="${ENDPOINT}?${QS}"

call_api GET "$ENDPOINT"
