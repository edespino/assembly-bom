#!/usr/bin/env bash
# RELEASING.md names no separate build. cargo test in the test step compiles
# this tree. This step does not run cargo and is not a compile result.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-rs
casbin_rc1_gpg_path
casbin_rc1_one_tree
echo "[casbin-rc1] RELEASING.md names no separate build."
echo "[casbin-rc1] The test step cargo test compiles this tree."
echo "[casbin-rc1] This step does not compile."
exit 0
