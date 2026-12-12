#!/usr/bin/env bash
# Fetch one pycasbin listing, then download those names into the
# pycasbin artifact directory. A failed fetch stops the step.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name pycasbin
casbin_rc1_discover_release
