#!/usr/bin/env bash
# Fetch one casbin-rs listing, then download those names into the
# casbin-rs artifact directory. A failed fetch stops the step.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-rs
casbin_rc1_discover_release
