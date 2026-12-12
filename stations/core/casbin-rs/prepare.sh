#!/usr/bin/env bash
# Install stable Rust under $HOME/toolchains. Does not write the extract.
# Does not edit the shell startup files.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-rs
casbin_rc1_gpg_path
casbin_rc1_rust
echo "[casbin-rc1] rustc: $(command -v rustc)"
rustc --version
echo "[casbin-rc1] cargo: $(command -v cargo)"
cargo --version
