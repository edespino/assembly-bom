#!/usr/bin/env bash
# Claimed PyCasbin build commands. Writes dist/ inside the extract.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name pycasbin
casbin_rc1_gpg_path
casbin_rc1_python
casbin_rc1_one_tree
export PATH="$(dirname "$PYTHON"):${PATH}"
cd "$TREE"
echo "[casbin-rc1] python -m pip install -r requirements_dev.txt coverage build twine"
"$PYTHON" -m pip install -r requirements_dev.txt coverage build twine
echo "[casbin-rc1] python -m build"
"$PYTHON" -m build
echo "[casbin-rc1] python -m twine check --strict dist/*"
"$PYTHON" -m twine check --strict dist/*
