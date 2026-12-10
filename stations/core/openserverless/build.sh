#!/usr/bin/env bash
# Documented developer build from README.md at the vote tag: task build.
# Do not use stations/generic/build.sh: that script requires a Makefile.
# Do not run the Ubuntu wrapper: this host is Rocky, and the README says
# that script is for Ubuntu 22+ or Debian 11+.
set -euo pipefail
# The tool log is readable by the login user only.
umask 077

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-build] ERROR: this step is openserverless-only" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
export PATH="${HOME}/opt/task/bin:/opt/go/bin:/usr/local/bin:${PATH}"
export GIT_AUTHOR_NAME=review
export GIT_AUTHOR_EMAIL=review@localhost
export GIT_COMMITTER_NAME=review
export GIT_COMMITTER_EMAIL=review@localhost

if ! top_list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -print); then
  echo "[openserverless-build] ERROR: cannot list $COMPONENT_DIR"
  exit 1
fi
if [[ -z "$top_list" || "$top_list" == *$'\n'* ]]; then
  echo "[openserverless-build] ERROR: expected one extracted tree"
  exit 1
fi
tree=$top_list
if [[ -L "$tree" || ! -d "$tree" || ! -r "$tree" || ! -x "$tree" ]]; then
  echo "[openserverless-build] ERROR: extracted tree is not a readable directory"
  exit 1
fi
for doc in Taskfile.yml README.md; do
  if [[ ! -f "$tree/$doc" || -L "$tree/$doc" || ! -r "$tree/$doc" ]]; then
    echo "[openserverless-build] ERROR: $doc is not a readable regular file in the tree"
    exit 1
  fi
done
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
echo "[openserverless-build] tree: $(basename "$tree")"
set +e
# Email addresses are replaced before the console and the log see them.
(cd "$tree" && task build) 2>&1 | sed -u -E 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/<address>/g' | tee "$log"
st=("${PIPESTATUS[@]}")
set -e
build_rc=${st[0]}
if [[ "${st[1]}" -ne 0 || "${st[2]}" -ne 0 ]]; then
  echo "[openserverless-build] ERROR: could not write $log"
  exit 1
fi
echo "[openserverless-build] TASK_BUILD_EXIT: $build_rc"
if [[ "$build_rc" -ne 0 ]]; then
  echo "[openserverless-build] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-build] RESULT: PASS"
exit 0
