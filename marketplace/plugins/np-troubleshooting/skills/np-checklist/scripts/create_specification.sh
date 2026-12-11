#!/bin/bash
#
# create_specification.sh - Create a checklist specification (version 1)
#
# Usage:
#   create_specification.sh --nrn <nrn> --name <name> --definition-file <path> [--description <text>]
#
# Validates first, with the same body as validate_specification.sh, and stops before
# writing on valid:false. Then POST /approval/checklist/specification. The server mints
# the id and `derived_expression`, and stamps the creator from the caller's token.
# Warnings of the save go to stderr. --definition-file is YAML or JSON.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

NRN=""; NAME=""; DEF_FILE=""; DESCRIPTION=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --nrn) NRN="$2"; shift 2 ;;
        --name) NAME="$2"; shift 2 ;;
        --definition-file) DEF_FILE="$2"; shift 2 ;;
        --description) DESCRIPTION="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg nrn "$NRN"
require_arg name "$NAME"
require_arg definition-file "$DEF_FILE"

DEFINITION="$(load_definition_file "$DEF_FILE")"

DATA=$(jq -n \
    --arg nrn "$NRN" \
    --arg name "$NAME" \
    --arg description "$DESCRIPTION" \
    --argjson definition "$DEFINITION" \
    '{nrn: $nrn, name: $name, definition: $definition}
     | if $description != "" then . + {description: $description} else . end')

validate_definition "$DATA" || exit 1

call_api POST "$(approval_path "checklist/specification")" "$DATA"
print_warnings
