#!/usr/bin/env bash
# Remove the lua-casbin artifact directory, then run generic discover.
# Generic discover keeps an archive, a signature, or a checksum when
# that filename is already present. Clearing the directory makes the
# three files one new set. Later stations read this same directory.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name lua-casbin
casbin_rc1_require_listing_names
casbin_rc1_clear_artifact_dir
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../generic" && pwd)/apache-discover-and-verify-release.sh"
