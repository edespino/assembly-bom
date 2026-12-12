#!/usr/bin/env bash
# Claimed PyCasbin test commands. Repeats the pip install so -s test can run alone.
# Not run: Python 3.9, 3.10, 3.11, 3.13, macOS, Windows, pytest.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name pycasbin
casbin_rc1_gpg_path
: "${CONFORMANCE_REPO:?CONFORMANCE_REPO is unset}"
: "${CONFORMANCE_COMMIT:?CONFORMANCE_COMMIT is unset}"
casbin_rc1_python
casbin_rc1_one_tree
casbin_rc1_conformance \
  "${CASBIN_RC1_ROOT}/conformance-py-${CONFORMANCE_COMMIT}" \
  "$CONFORMANCE_REPO" \
  "$CONFORMANCE_COMMIT"
export CASBIN_CONFORMANCE_DIR="${CASBIN_RC1_ROOT}/conformance-py-${CONFORMANCE_COMMIT}/conformance"
if [[ ! -d "$CASBIN_CONFORMANCE_DIR" ]]; then
  echo "[casbin-rc1] conformance directory missing: ${CASBIN_CONFORMANCE_DIR}" >&2
  exit 1
fi
export PATH="$(dirname "$PYTHON"):${PATH}"
cd "$TREE"
echo "[casbin-rc1] CASBIN_CONFORMANCE_DIR=${CASBIN_CONFORMANCE_DIR}"
echo "[casbin-rc1] python -m pip install -r requirements_dev.txt coverage build twine"
"$PYTHON" -m pip install -r requirements_dev.txt coverage build twine
echo "[casbin-rc1] python -m unittest discover -s tests -t tests"
"$PYTHON" -m unittest discover -s tests -t tests
echo "[casbin-rc1] python -m black --check ."
"$PYTHON" -m black --check .
echo "[casbin-rc1] python -m unittest discover -s .github/scripts -p test_*.py"
"$PYTHON" -m unittest discover -s .github/scripts -p 'test_*.py'
