#!/usr/bin/env bash
# Require the Casbin Elixir release URL to carry the pinned version and
# candidate, and each discovered source name to carry the version.
# Generic structure validation is unchanged.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_require_release_pins
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../generic" && pwd)/apache-validate-release-structure.sh"
