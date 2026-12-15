#!/usr/bin/env bash
# Header check at commit f08655b0. The project runs it in
# .github/workflows/ci.yml at the "Check documentation source headers"
# step: node scripts/asf-license-headers.mjs check
# There is no RAT config, no pom, no .licenserc.yaml, and no
# licenserc.toml. Do not run RAT. Node comes from prepare and lives
# outside this extract.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-headers] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
export PATH="${HOME}/opt/node-v26.14.0/bin:${PATH}"

if ! command -v node >/dev/null 2>&1; then
  echo "[maka-headers] ERROR: node not found; run prepare first"
  exit 1
fi

mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[maka-headers] ERROR: expected one extract under $COMPONENT_DIR, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
if [[ -L "$tree" ]]; then
  echo "[maka-headers] ERROR: extract root is a symlink"
  exit 1
fi
echo "[maka-headers] Tree: $tree"
echo "[maka-headers] node: $(node --version)"

if ! out=$(cd "$tree" && find . \( -name target -o -name node_modules \) -print); then
  echo "[maka-headers] ERROR: could not scan the extract"
  exit 1
fi
if [[ -n "$out" ]]; then
  echo "[maka-headers] ERROR: extract is not fresh"
  printf '%s\n' "$out" | head -n 20
  exit 1
fi

cd "$tree"
echo "[maka-headers] Command: node scripts/asf-license-headers.mjs check"
set +e
node scripts/asf-license-headers.mjs check
rc=$?
set -e
echo "[maka-headers] HEADER_EXIT: $rc"
if [[ "$rc" -ne 0 ]]; then
  echo "[maka-headers] RESULT: FAIL"
  exit 1
fi
echo "[maka-headers] RESULT: PASS"
exit 0
