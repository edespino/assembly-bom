#!/usr/bin/env bash
# Check the Casbin Elixir release URL and the discovered names in the
# artifact directory this component uses. Generic structure validation is
# not used.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_validate_release_structure
