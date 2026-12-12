#!/usr/bin/env bash
# Fetch one lua-casbin listing, then download those names into the
# lua-casbin artifact directory. A failed fetch stops the step.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name lua-casbin
casbin_rc1_discover_release
