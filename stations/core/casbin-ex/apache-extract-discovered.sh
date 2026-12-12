#!/usr/bin/env bash
# Unpack each discovered Casbin Elixir archive into an empty directory.
# Check the unpack status and publish one directory per archive.
# A failed unpack removes the partial tree. Generic extract is not used.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_extract_discovered
