#!/usr/bin/env bash
# Remove a previous Casbin Elixir extract, then run generic extract.
# A directory whose name matches the archive is not that archive.
# A failed extract removes the partial tree.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_clear_component_dir
if ! bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../generic" && pwd)/apache-extract-discovered.sh"; then
  casbin_rc1_clear_component_dir
  exit 1
fi
