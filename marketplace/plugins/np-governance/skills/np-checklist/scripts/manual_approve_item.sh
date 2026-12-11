#!/bin/bash
#
# manual_approve_item.sh - Answer a manual checklist item: approve, reject or withdraw
#
# Usage:
#   manual_approve_item.sh --approval-id <id> --item-id <item_id> \
#                          --decision <approve|reject|withdraw> \
#                          [--message <text>] [--inputs <json>] [--reason <text>]
#
# PATCH /approval/{id}/checklist/items/{itemId} with {status, message?, inputs?, reason?}.
# approve sends status passed, reject sends failed, withdraw sends pending. withdraw
# takes back a passed or failed answer and takes no --message or --inputs.
# The caller is read from the token, never from the body. Only items of type manual
# take a person's answer (an override item among them, when it is manual).
#
# --message is the comment. An item with `require_comment` needs a message of its own on
# approve and on reject: the previous message does not count, and --reason is not a comment.
# Without one the API answers 422 ("One or more item validations failed") with errors[]
# holding a `comment.required` entry; the script prints the body and each entry, and exits 1.
# --inputs is the form, a JSON object checked against the item's `inputs` schema on approve.
# --reason says why the answer was given or changed; it is kept in the run's event
# trail, never on the item or its message.
# Validations that read the actor gate all three decisions; the rest judge only approve.
# An item with an external validation in progress answers 409.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

APPROVAL_ID=""; ITEM_ID=""; DECISION=""; MESSAGE=""; INPUTS=""; REASON=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --approval-id) APPROVAL_ID="$2"; shift 2 ;;
        --item-id) ITEM_ID="$2"; shift 2 ;;
        --decision) DECISION="$2"; shift 2 ;;
        --message) MESSAGE="$2"; shift 2 ;;
        --inputs) INPUTS="$2"; shift 2 ;;
        --reason) REASON="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg approval-id "$APPROVAL_ID"
require_arg item-id "$ITEM_ID"
require_arg decision "$DECISION"
[ -n "$INPUTS" ] && require_json inputs "$INPUTS"

case "$DECISION" in
    approve)  STATUS="passed" ;;
    reject)   STATUS="failed" ;;
    withdraw) STATUS="pending" ;;
    *) echo "Error: --decision must be approve, reject or withdraw" >&2; exit 1 ;;
esac

if [ "$DECISION" = "withdraw" ] && { [ -n "$MESSAGE" ] || [ -n "$INPUTS" ]; }; then
    echo "Error: --message and --inputs do not apply to withdraw" >&2
    exit 1
fi

DATA=$(jq -n \
    --arg status "$STATUS" \
    --arg message "$MESSAGE" \
    --argjson inputs "${INPUTS:-null}" \
    --arg reason "$REASON" \
    '{status: $status}
     | if $message != "" then . + {message: $message} else . end
     | if $inputs != null then . + {inputs: $inputs} else . end
     | if $reason != "" then . + {reason: $reason} else . end')

call_api PATCH "$(approval_path "$(urlencode "$APPROVAL_ID")/checklist/items/$(urlencode "$ITEM_ID")")" "$DATA"
