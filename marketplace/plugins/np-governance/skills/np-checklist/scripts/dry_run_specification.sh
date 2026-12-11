#!/bin/bash
#
# dry_run_specification.sh - Preview a checklist against a context (no run is created)
#
# Usage:
#   dry_run_specification.sh --nrn <nrn> --action <entity:action> --context-file <path> \
#                            [--entity <entity>] [--entity-id <id>] [--dimensions <json object>] \
#                            [--approval-mode auto|checklist|policy]
#
# POST /approval/dry-run. There is no dry run by specification id: the approval action is
# resolved from --nrn, --action and --dimensions (and --entity when passed), and the specification linked to it is
# evaluated. To preview a specification, link it first (set_action_specification.sh).
#
# --dimensions is a flat JSON object of string values, sent as the body's `dimensions`. The API takes the action
# whose stored dimensions are all among the ones sent. With none sent, only an action with
# no stored dimensions matches: an action scoped by dimensions needs them here.
#
# --context-file (YAML or JSON) is sent as `context`: a checklist preview evaluates that
# document, with no lookups on the entity; a policy preview ignores it and needs --entity-id. On a group, a composite preview builds the group's context
# when the document lists no deployments[], and a one-action group cuts deployments[] to
# the deployments that action gates.
# --approval-mode defaults to `checklist`: an action with no linked specification is an
# error, not a silent fallback to policies. `auto` picks the checklist when the action
# has one; `policy` previews the policy branch.
# For a deployment group gated by its children's actions, pass --entity deployment_group
# and --entity-id: the preview applies the same rule as a real request. A group with an
# action of its own previews as that action. Without --entity-id no children are found: with the
# default `checklist` mode the call answers 400 ("could not be honoured"); only `auto` and
# `policy` show no checklist for the group.
#
# Prints mode, specification_snapshot, preview.items[] (predicted_status and message per
# item) and preview.aggregate_prediction.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

NRN=""; ACTION=""; CONTEXT_FILE=""; ENTITY=""; ENTITY_ID=""; DIMENSIONS=""; APPROVAL_MODE="checklist"
while [[ $# -gt 0 ]]; do
    case $1 in
        --nrn) NRN="$2"; shift 2 ;;
        --action) ACTION="$2"; shift 2 ;;
        --context-file) CONTEXT_FILE="$2"; shift 2 ;;
        --entity) ENTITY="$2"; shift 2 ;;
        --entity-id) ENTITY_ID="$2"; shift 2 ;;
        --dimensions) DIMENSIONS="$2"; shift 2 ;;
        --approval-mode) APPROVAL_MODE="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg nrn "$NRN"
require_arg action "$ACTION"
require_arg context-file "$CONTEXT_FILE"
[ -n "$ENTITY_ID" ] && require_int entity-id "$ENTITY_ID"
if [ -n "$DIMENSIONS" ] && ! printf '%s' "$DIMENSIONS" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "Error: --dimensions must be a JSON object" >&2
    exit 1
fi

case "$APPROVAL_MODE" in
    auto|checklist|policy) ;;
    *) echo "Error: --approval-mode must be auto, checklist or policy" >&2; exit 1 ;;
esac

CONTEXT="$(load_definition_file "$CONTEXT_FILE")"

DATA=$(jq -n \
    --arg nrn "$NRN" \
    --arg action "$ACTION" \
    --arg entity "$ENTITY" \
    --arg entity_id "$ENTITY_ID" \
    --arg approval_mode "$APPROVAL_MODE" \
    --argjson dimensions "${DIMENSIONS:-null}" \
    --argjson context "$CONTEXT" \
    '{nrn: $nrn, action: $action, context: $context, approval_mode: $approval_mode}
     | if $entity != "" then . + {entity: $entity} else . end
     | if $entity_id != "" then . + {entity_id: ($entity_id | tonumber)} else . end
     | if $dimensions != null then . + {dimensions: $dimensions} else . end')

call_api POST "$(approval_path "dry-run")" "$DATA"
