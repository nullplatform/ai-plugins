#!/bin/bash
#
# validate_specification.sh - Check a specification definition without saving it
#
# Usage:
#   validate_specification.sh --nrn <nrn> --name <name> --definition-file <path> [--description <text>]
#
# POST /approval/checklist/specification/validate with {nrn, name, description, definition}.
# Answers 200 with {valid, errors[], warnings[]} for a valid and an invalid definition alike;
# nothing is stored.
# Prints the response. Exits 1 on valid:false, with one `<rule>: <message>` line per
# error on stderr. Warnings go to stderr and do not change the exit code.
# --definition-file is YAML (.yaml/.yml) or JSON (.json).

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
printf '%s\n' "$API_BODY"
print_warnings
