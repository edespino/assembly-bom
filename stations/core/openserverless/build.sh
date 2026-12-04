#!/usr/bin/env bash
# Documented developer build from README.md at the vote tag: task build.
# Do not use stations/generic/build.sh: that script requires a Makefile.
# Do not run the Ubuntu wrapper: this host is Rocky, and the README says
# that script is for Ubuntu 22+ or Debian 11+.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-build] ERROR: this step is openserverless-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
export PATH="${HOME}/opt/task/bin:/opt/go/bin:/usr/local/bin:${PATH}"
export GIT_AUTHOR_NAME=review
export GIT_AUTHOR_EMAIL=review@localhost
export GIT_COMMITTER_NAME=review
export GIT_COMMITTER_EMAIL=review@localhost

mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[openserverless-build] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
if [[ ! -f "$tree/Taskfile.yml" || ! -f "$tree/README.md" ]]; then
  echo "[openserverless-build] ERROR: extracted tree has no Taskfile.yml and README.md"
  exit 1
fi
if ! grep -q 'task build' "$tree/README.md"; then
  echo "[openserverless-build] ERROR: README.md does not document task build"
  exit 1
fi
command -v task >/dev/null 2>&1 || { echo "[openserverless-build] ERROR: task not on PATH"; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "[openserverless-build] ERROR: docker not on PATH"; exit 1; }
sudo systemctl is-active docker

log="$PARTS_DIR/review-output/$NAME/task-build.log"
mkdir -p "$(dirname "$log")"
echo "[openserverless-build] task: $(task --version)"
echo "[openserverless-build] tree: $tree"
set +e
(cd "$tree" && task build) 2>&1 | tee "$log"
build_rc=${PIPESTATUS[0]}
set -e
echo "[openserverless-build] TASK_BUILD_EXIT: $build_rc"
if [[ "$build_rc" -ne 0 ]]; then
  echo "[openserverless-build] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-build] RESULT: PASS"
exit 0
