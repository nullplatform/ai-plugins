#!/bin/bash
#
# delete_specification.sh - Delete one version of a checklist specification
#
# Usage:
#   delete_specification.sh --id <spec_id>
#
# DELETE /approval/checklist/specification/{id}. The version is marked deleted, not
# erased, and success prints nothing (204). While an action links the version the API
# answers 409; unlink it first (remove_action_specification.sh). Runs already started
# keep their snapshot.

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

ID=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --id) ID="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

require_arg id "$ID"

call_api DELETE "$(approval_path "checklist/specification/$(urlencode "$ID")")"
