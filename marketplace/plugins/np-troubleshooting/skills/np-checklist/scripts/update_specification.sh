#!/bin/bash
#
# update_specification.sh - Update a checklist specification (mints a new version)
#
# Usage:
#   update_specification.sh --id <spec_id> [--definition-file <path>] [--name <name>] [--description <text>]
#
# PATCH /approval/checklist/specification/{id}. At least one flag besides --id is required.
# A specification version is immutable: every successful update creates a new version
# with a new id, and an action keeps pointing at the old id until set_action_specification.sh
# links the returned one.
# With --definition-file, it first reads the specification for its NRN, name and
# description, validates the new definition under the final name, and stops before
# writing on valid:false. Without one, the server re-checks the stored definition.
# The PATCH has no status: to retire a specification, use delete_specification.sh.
# Warnings of the save go to stderr. --definition-file is YAML or JSON.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

ID=""; NAME=""; DESCRIPTION=""; DEF_FILE=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --id) ID="$2"; shift 2 ;;
        --name) NAME="$2"; shift 2 ;;
        --description) DESCRIPTION="$2"; shift 2 ;;
        --definition-file) DEF_FILE="$2"; shift 2 ;;
        --status)
            echo "Error: --status is not supported: the PATCH ignores it. To retire a specification, use delete_specification.sh." >&2
            exit 1 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg id "$ID"

if [ -z "$NAME" ] && [ -z "$DESCRIPTION" ] && [ -z "$DEF_FILE" ]; then
    echo "Error: at least one of --definition-file, --name or --description is required" >&2
    exit 1
fi

ENDPOINT="$(approval_path "checklist/specification/$(urlencode "$ID")")"

if [ -n "$DEF_FILE" ]; then
    DEFINITION="$(load_definition_file "$DEF_FILE")"

    api_request GET "$ENDPOINT" || exit 1
    VALIDATE_BODY=$(printf '%s' "$API_BODY" | jq \
        --arg name "$NAME" \
        --arg description "$DESCRIPTION" \
        --argjson definition "$DEFINITION" \
        '{nrn: .nrn,
          name: (if $name != "" then $name else .name end),
          description: (if $description != "" then $description else .description end),
          definition: $definition}
         | with_entries(select(.value != null))') || {
        echo "Error: could not read the specification's NRN and name" >&2
        exit 1
    }
    validate_definition "$VALIDATE_BODY" || exit 1
fi

DATA=$(jq -n \
    --arg name "$NAME" \
    --arg description "$DESCRIPTION" \
    --argjson definition "${DEFINITION:-null}" \
    '{}
     | if $name != "" then . + {name: $name} else . end
     | if $description != "" then . + {description: $description} else . end
     | if $definition != null then . + {definition: $definition} else . end')

call_api PATCH "$ENDPOINT" "$DATA"
print_warnings
