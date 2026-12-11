#!/bin/bash
#
# set_action_specification.sh - Link a checklist specification to an approval action
#
# Usage:
#   set_action_specification.sh --action-id <id> --specification-id <spec_id>
#
# POST /approval/action/{id}/checklist_specification with {checklist_specification_id}.
# Answers 200 with the action's id, nrn, entity, action and checklist_specification_id.
# Linking replaces any specification already linked. Answers 409 while the action has
# policies attached: an action uses policies or a checklist, never both. A deleted
# or unknown specification is a 404.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

ACTION_ID=""; SPECIFICATION_ID=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --action-id) ACTION_ID="$2"; shift 2 ;;
        --specification-id) SPECIFICATION_ID="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg action-id "$ACTION_ID"
require_arg specification-id "$SPECIFICATION_ID"

DATA=$(jq -n --arg s "$SPECIFICATION_ID" '{checklist_specification_id: $s}')

call_api POST "$(approval_path "action/$(urlencode "$ACTION_ID")/checklist_specification")" "$DATA"
