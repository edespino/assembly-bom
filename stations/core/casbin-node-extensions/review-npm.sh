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
  for legal in LICENSE NOTICE DISCLAIMER; do
    if printf '%s\n' "$listing" | grep -qx "package/$legal"; then
      echo "[casbin-node-extensions-review-npm] present: $artifact package/$legal"
    else
      echo "[casbin-node-extensions-review-npm] ERROR: $artifact has no package/$legal"
      fail=1
    fi
  done
  pkg=$(tar -xOzf "$file" package/package.json)
  parsed=$(printf '%s' "$pkg" | python3 -c 'import json,sys
p=json.load(sys.stdin)
print(p.get("name") or "")
print(p.get("version") or "")')
  pkg_name=$(printf '%s\n' "$parsed" | sed -n '1p')
  pkg_version=$(printf '%s\n' "$parsed" | sed -n '2p')
  echo "[casbin-node-extensions-review-npm] package name: ${pkg_name:-missing}"
  echo "[casbin-node-extensions-review-npm] package version: ${pkg_version:-missing}"
  if [[ -z "$pkg_name" || -z "$pkg_version" ]]; then
    echo "[casbin-node-extensions-review-npm] ERROR: $artifact package.json has no name or version"
    fail=1
    continue
  fi
  stem=${pkg_name#@}
  stem=${stem//\//-}
  expect="${stem}-${pkg_version}-incubating.tgz"
  if [[ "$artifact" != "$expect" ]]; then
    echo "[casbin-node-extensions-review-npm] ERROR: $artifact is not $expect"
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
