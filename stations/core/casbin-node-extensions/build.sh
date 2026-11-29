#!/usr/bin/env bash
# The vote names this build. Node was installed by prepare. It is not on the image.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "casbin-node-extensions" ]]; then
  echo "[casbin-node-extensions-build] ERROR: this step is casbin-node-extensions-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
NODE_BIN="${HOME}/opt/node-v22.23.5/bin"
export PATH="${NODE_BIN}:${PATH}"

mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[casbin-node-extensions-build] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
echo "[casbin-node-extensions-build] Tree: $tree"
echo "[casbin-node-extensions-build] node: $(command -v node) $(node --version)"
echo "[casbin-node-extensions-build] pnpm: $(command -v pnpm) $(pnpm --version)"

cd "$tree"
corepack enable
corepack prepare pnpm@10.31.0 --activate
pnpm install --frozen-lockfile
pnpm run build:all
echo "[casbin-node-extensions-build] RESULT: PASS"
exit 0
