#!/usr/bin/env bash
# Review each npm tarball outside the source tree.
# Do not extract one into the component directory.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "casbin-node-extensions" ]]; then
  echo "[casbin-node-extensions-review-npm] ERROR: this step is casbin-node-extensions-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
review_dir="$PARTS_DIR/${NAME}-npm"
rm -rf "$review_dir"
mkdir -p "$review_dir"

mapfile -t bins < <(sed '/^$/d' "$ARTIFACT_PATH/.discovered-bin-artifacts" | sort)
if [[ ${#bins[@]} -eq 0 ]]; then
  echo "[casbin-node-extensions-review-npm] ERROR: no npm tarballs"
  exit 1
fi

fail=0
for artifact in "${bins[@]}"; do
  file="$ARTIFACT_PATH/$artifact"
  echo "[casbin-node-extensions-review-npm] Tarball: $artifact"
  if [[ ! -f "$file" ]]; then
    echo "[casbin-node-extensions-review-npm] ERROR: missing $artifact"
    fail=1
    continue
  fi
  listing=$(tar -tzf "$file")
  if ! printf '%s\n' "$listing" | grep -qx 'package/package.json'; then
    echo "[casbin-node-extensions-review-npm] ERROR: $artifact has no package/package.json"
    fail=1
    continue
  fi
  pkg=$(tar -xOzf "$file" package/package.json)
  pkg_name=$(printf '%s\n' "$pkg" | awk -F'"' '/"name"/ {print $4; exit}')
  echo "[casbin-node-extensions-review-npm] package name: ${pkg_name:-missing}"
  if [[ -z "$pkg_name" ]]; then
    echo "[casbin-node-extensions-review-npm] ERROR: $artifact package.json has no name"
    fail=1
  fi
done

if [[ "$fail" -ne 0 ]]; then
  echo "[casbin-node-extensions-review-npm] RESULT: FAIL"
  exit 1
fi
echo "[casbin-node-extensions-review-npm] npm tarballs reviewed outside the source tree: ${#bins[@]}"
echo "[casbin-node-extensions-review-npm] RESULT: PASS"
exit 0
