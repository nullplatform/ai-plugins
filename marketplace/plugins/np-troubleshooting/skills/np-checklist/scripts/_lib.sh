#!/bin/bash
#
# _lib.sh - Shared helpers for the np-checklist scripts. Source it; do not run it.
#
# Every call goes through the np-api skill (NP_API) to api.nullplatform.com/approval/*.
# Authentication is np-api's: NP_API_KEY, NP_TOKEN or an `np login` session.
#
# Exit codes, for every script:
#   0  success
#   1  usage error; an API error; `validate` answered valid:false; np-api itself failed;
#      a non-empty response that is not JSON (a gateway page)
#
# An API error is a JSON object with a numeric `status` >= 400 and a `title`.
# On one, stdout carries the raw body and stderr carries `Error <status>: <title>`,
# then `detail`, then one `<rule or code>: <message>` line per errors[] entry (an entry
# with a `validation_id` or only a `path` shows that in place of the rule).
# Warnings go to stderr as `Warning <rule>: <message>` and never change the exit code.
#
# Helpers:
#   approval_path <endpoint>        gateway path under /approval
#   urlencode <string>              percent-encode for a path or query value
#   require_arg <name> <value>      exit 1 when the value is empty
#   require_int <name> <value>      exit 1 unless the value is a non-negative integer
#   require_json <name> <value>     exit 1 unless the value is valid JSON
#   load_definition_file <path>     emit a YAML or JSON file as JSON
#   api_request <method> <path> [<json body>]   set API_BODY; return 1 on an error
#   call_api <method> <path> [<json body>]      api_request, then print the body
#   print_warnings [<json>]         warnings[] of API_BODY (or of the argument) to stderr
#   validate_definition <body>      POST specification/validate; return 1 on valid:false

set -e

# Path to np-api wrapper. Use ${CLAUDE_PLUGIN_ROOT} if available, else relative.
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
    NP_API="${CLAUDE_PLUGIN_ROOT}/skills/np-api/scripts/fetch_np_api_url.sh"
else
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    NP_API="${SCRIPT_DIR}/../../np-api/scripts/fetch_np_api_url.sh"
fi

if [ ! -x "$NP_API" ]; then
    echo "Error: np-api fetch script not found at $NP_API" >&2
    echo "Make sure the np-api skill is installed alongside np-checklist." >&2
    exit 1
fi

APPROVAL_PREFIX="/approval"

approval_path() {
    echo "${APPROVAL_PREFIX}/$1"
}

# Percent-encode the UTF-8 bytes of $1, in any locale.
urlencode() {
    jq -rn --arg v "$1" '$v|@uri'
}

require_arg() {
    local name="$1"
    local value="$2"
    if [ -z "$value" ]; then
        echo "Error: --${name} is required" >&2
        exit 1
    fi
}

require_int() {
    local name="$1"
    local value="$2"
    case "$value" in
        ''|*[!0-9]*)
            echo "Error: --${name} must be a non-negative integer" >&2
            exit 1 ;;
    esac
}

require_json() {
    local name="$1"
    local value="$2"
    if ! printf '%s' "$value" | jq -e . >/dev/null 2>&1; then
        echo "Error: --${name} is not valid JSON" >&2
        exit 1
    fi
}

# The last response body, set by api_request.
API_BODY=""

# Send a request through np-api and keep the body in API_BODY. Returns 1, after
# printing the raw body to stdout and the summary to stderr, when np-api fails, the
# body is not JSON (a gateway page), or the body is an API error (see the header).
# A 204 leaves API_BODY empty.
api_request() {
    local method="$1"
    local endpoint="$2"
    local data="${3:-}"
    local rc=0

    API_BODY=""
    if [ "$method" = "GET" ] || [ "$method" = "HEAD" ]; then
        API_BODY=$("$NP_API" "$endpoint") || rc=$?
    elif [ -n "$data" ]; then
        API_BODY=$("$NP_API" --method "$method" --data "$data" "$endpoint") || rc=$?
    else
        API_BODY=$("$NP_API" --method "$method" "$endpoint") || rc=$?
    fi

    if [ "$rc" -ne 0 ]; then
        [ -n "$API_BODY" ] && printf '%s\n' "$API_BODY"
        echo "Error: np-api failed (exit ${rc})" >&2
        return 1
    fi

    if [ -n "$API_BODY" ] && ! printf '%s' "$API_BODY" | jq -e . >/dev/null 2>&1; then
        printf '%s\n' "$API_BODY"
        echo "Error: the response is not JSON" >&2
        return 1
    fi

    if printf '%s' "$API_BODY" | jq -e '
            type == "object" and (.status | type == "number") and .status >= 400
            and (.title | type == "string")' >/dev/null 2>&1; then
        printf '%s\n' "$API_BODY"
        printf '%s' "$API_BODY" | jq -r '
            "Error \(.status): \(.title)",
            (if (.detail | type == "string") and .detail != "" then .detail else empty end),
            ((.errors // []) | if type == "array" then .[] else empty end
             | if type == "object" then "\(.rule // .code // .validation_id // .path // "error"): \(.message // "")" else tostring end)' >&2
        return 1
    fi
    return 0
}

call_api() {
    api_request "$@" || return 1
    if [ -n "$API_BODY" ]; then
        printf '%s\n' "$API_BODY"
    fi
}

# Print warnings[] of a response (default: API_BODY) to stderr.
print_warnings() {
    local body="${1:-$API_BODY}"
    printf '%s' "$body" | jq -r '
        (.warnings // []) | if type == "array" then .[] else empty end
        | "Warning \(.rule // "warning"): \(.message // "")"' >&2 2>/dev/null || true
}

# POST a specification body ({nrn, name, description?, definition}) to the validate
# route. Returns 0 on valid:true (the warnings stay in API_BODY). Returns 1 on valid:false
# (raw body on stdout, `Error: ...` and one `<rule>: <message>` line per error on
# stderr), on an API error, or on a body that carries no boolean `valid`.
validate_definition() {
    api_request POST "$(approval_path "checklist/specification/validate")" "$1" || return 1
    local valid
    valid=$(printf '%s' "$API_BODY" | jq -r 'if type == "object" then (.valid | tostring) else "" end' 2>/dev/null) || valid=""
    case "$valid" in
        true)
            return 0 ;;
        false)
            printf '%s\n' "$API_BODY"
            echo "Error: the specification is not valid" >&2
            printf '%s' "$API_BODY" | jq -r '
                (.errors // []) | .[] | "\(.rule // .code // .validation_id // .path // "error"): \(.message // "")"' >&2
            print_warnings
            return 1 ;;
        *)
            printf '%s\n' "$API_BODY"
            echo "Error: validate answered without a boolean 'valid'" >&2
            return 1 ;;
    esac
}

# Read a YAML or JSON file and emit it as JSON; exit 1 when it is not valid JSON or
# YAML. YAML needs python3 with pyyaml. Run it in a command substitution:
# DEFINITION="$(load_definition_file "$FILE")".
load_definition_file() {
    local out
    out="$(_read_definition_file "$1")" || exit 1
    if ! printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
        echo "Error: $1 is not valid JSON or YAML" >&2
        exit 1
    fi
    printf '%s\n' "$out"
}

_read_definition_file() {
    local path="$1"
    if [ ! -f "$path" ]; then
        echo "Error: file not found: $path" >&2
        exit 1
    fi
    case "$path" in
        *.json)
            cat "$path"
            ;;
        *.yaml|*.yml)
            if ! command -v python3 >/dev/null 2>&1; then
                echo "Error: python3 is required to read YAML files" >&2
                exit 1
            fi
            python3 -c "
import sys, json
try:
    import yaml
except ImportError:
    sys.stderr.write('Error: pyyaml is required. Install with: pip3 install pyyaml\n')
    sys.exit(1)
with open(sys.argv[1]) as f:
    print(json.dumps(yaml.safe_load(f)))
" "$path"
            ;;
        *)
            # Unknown extension: accept it only if it parses as JSON.
            if jq empty "$path" 2>/dev/null; then
                cat "$path"
            else
                echo "Error: cannot determine file format for $path (use .json/.yaml/.yml)" >&2
                exit 1
            fi
            ;;
    esac
}
