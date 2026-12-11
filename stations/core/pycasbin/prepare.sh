#!/usr/bin/env bash
# Install Python 3.12 under $HOME/toolchains. Does not write the extract.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name pycasbin
casbin_rc1_gpg_path
casbin_rc1_python
echo "[casbin-rc1] python: ${PYTHON}"
"$PYTHON" --version
