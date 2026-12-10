#!/usr/bin/env bash
# The archive's documented test: CONTRIBUTING.md line 38 at commit 05a8f90,
# "`just check` runs formatting, typechecks, tests, and license checks across
# the workspace." Runs in the tree build left, after `just setup` and
# `just build --release`. Tools come from prepare.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-test] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
work="$PARTS_DIR/${NAME}-build"
export PATH="${HOME}/opt/node-v26.14.0/bin:${HOME}/.cargo/bin:${PATH}"

mapfile -t trees < <(find "$work" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null)
if [[ ${#trees[@]} -ne 1 || ! -x "${trees[0]}/target/release/maka" ]]; then
  echo "[maka-test] ERROR: no built tree under $work; run build first"
  exit 1
fi
tree="${trees[0]}"
echo "[maka-test] Tree: $tree"
nextest_v=$(cargo nextest --version 2>&1)
deny_v=$(cargo deny --version 2>&1)
echo "[maka-test] cargo-nextest: ${nextest_v%%$'\n'*}"
echo "[maka-test] cargo-deny: ${deny_v%%$'\n'*}"

cd "$tree"
echo "[maka-test] Command: just check"
set +e
just check
rc=$?
set -e
echo "[maka-test] JUST_CHECK_EXIT: $rc"
if [[ "$rc" -ne 0 ]]; then
  echo "[maka-test] RESULT: FAIL"
  exit 1
fi
echo "[maka-test] RESULT: PASS"
exit 0
