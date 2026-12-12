#!/usr/bin/env bash
# The two ci.yml cargo test lines. CI sets CASBIN_CONFORMANCE_DIR only on
# the tokio line. Not run: wasm32, Windows, macOS, clippy, cargo fmt.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-rs
casbin_rc1_gpg_path
: "${CONFORMANCE_REPO:?CONFORMANCE_REPO is unset}"
: "${CONFORMANCE_COMMIT:?CONFORMANCE_COMMIT is unset}"
casbin_rc1_rust
casbin_rc1_one_tree
casbin_rc1_conformance \
  "${CASBIN_RC1_ROOT}/conformance-rs-${CONFORMANCE_COMMIT}" \
  "$CONFORMANCE_REPO" \
  "$CONFORMANCE_COMMIT"
conf="${CASBIN_RC1_ROOT}/conformance-rs-${CONFORMANCE_COMMIT}/conformance"
if [[ ! -d "$conf" ]]; then
  echo "[casbin-rc1] conformance directory missing: ${conf}" >&2
  exit 1
fi
cd "$TREE"
echo "[casbin-rc1] cargo test async-std, no CASBIN_CONFORMANCE_DIR, matching ci.yml"
cargo test --no-default-features --features runtime-async-std,cached,glob,ip,watcher,logging,incremental,explain
echo "[casbin-rc1] cargo test tokio, CASBIN_CONFORMANCE_DIR set, matching ci.yml"
CASBIN_CONFORMANCE_DIR="$conf" cargo test --no-default-features --features runtime-tokio,cached,glob,ip,watcher,logging,incremental,explain
