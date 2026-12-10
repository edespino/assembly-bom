#!/usr/bin/env bash
# Documented test from README.md at the vote tag: task test.
# Taskfile.yml runs testing/tests/all.sh with TEST_TYPE kind.
set -euo pipefail
# The tool log is readable by the login user only.
umask 077

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-test] ERROR: this step is openserverless-only" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
export PATH="${HOME}/opt/kind:${HOME}/opt/task/bin:/opt/go/bin:/usr/local/bin:${PATH}"

if ! top_list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -print); then
  echo "[openserverless-test] ERROR: cannot list $COMPONENT_DIR"
  exit 1
fi
if [[ -z "$top_list" || "$top_list" == *$'\n'* ]]; then
  echo "[openserverless-test] ERROR: expected one extracted tree"
  exit 1
fi
tree=$top_list
if [[ -L "$tree" || ! -d "$tree" || ! -r "$tree" || ! -x "$tree" ]]; then
  echo "[openserverless-test] ERROR: extracted tree is not a readable directory"
  exit 1
fi
for doc in Taskfile.yml README.md; do
  if [[ ! -f "$tree/$doc" || -L "$tree/$doc" || ! -r "$tree/$doc" ]]; then
    echo "[openserverless-test] ERROR: $doc is not a readable regular file in the tree"
    exit 1
  fi
done
if ! grep -q 'task test' "$tree/README.md"; then
  echo "[openserverless-test] ERROR: README.md does not document task test"
  exit 1
fi
command -v task >/dev/null 2>&1 || { echo "[openserverless-test] ERROR: task not on PATH"; exit 1; }
command -v kind >/dev/null 2>&1 || { echo "[openserverless-test] ERROR: kind not on PATH"; exit 1; }
sudo systemctl is-active docker

log="$PARTS_DIR/review-output/$NAME/task-test.log"
mkdir -p "$(dirname "$log")"
echo "[openserverless-test] kind: $(kind version)"
echo "[openserverless-test] tree: $(basename "$tree")"
set +e
# Email addresses are replaced before the console and the log see them.
(cd "$tree" && task test) 2>&1 | sed -u -E 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/<address>/g' | tee "$log"
st=("${PIPESTATUS[@]}")
set -e
test_rc=${st[0]}
if [[ "${st[1]}" -ne 0 || "${st[2]}" -ne 0 ]]; then
  echo "[openserverless-test] ERROR: could not write $log"
  exit 1
fi
echo "[openserverless-test] TASK_TEST_EXIT: $test_rc"
if [[ "$test_rc" -ne 0 ]]; then
  echo "[openserverless-test] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-test] RESULT: PASS"
exit 0
