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
  set +e
  identity=$(printf '%s' "$pkg" | python3 -c 'import json, re, sys
artifact = sys.argv[1]
try:
    data = json.load(sys.stdin)
except json.JSONDecodeError as exc:
    sys.stderr.write("package.json is not JSON: %s\n" % exc)
    sys.exit(2)
name = data.get("name")
version = data.get("version")
if not isinstance(name, str) or not isinstance(version, str):
    sys.stderr.write("name and version must be strings\n")
    sys.exit(2)
if (not name) or (not version) or re.search(r"[\r\n]", name) or re.search(r"[\r\n]", version):
    sys.stderr.write("name or version is empty or multiline\n")
    sys.exit(3)
stem = name[1:] if name.startswith("@") else name
stem = stem.replace("/", "-")
expect = "%s-%s-incubating.tgz" % (stem, version)
if artifact != expect:
    sys.stderr.write("%s is not %s\n" % (artifact, expect))
    sys.exit(1)
sys.stdout.write(name + "\n" + version + "\n")
' "$artifact")
  py_rc=$?
  set -e
  if [[ "$py_rc" -ne 0 ]]; then
    echo "[casbin-node-extensions-review-npm] ERROR: $artifact package identity failed"
    fail=1
    continue
  fi
  pkg_name=$(printf '%s\n' "$identity" | sed -n '1p')
  pkg_version=$(printf '%s\n' "$identity" | sed -n '2p')
  echo "[casbin-node-extensions-review-npm] package name: $pkg_name"
  echo "[casbin-node-extensions-review-npm] package version: $pkg_version"
done

if [[ "$fail" -ne 0 ]]; then
  echo "[casbin-node-extensions-review-npm] RESULT: FAIL"
  exit 1
fi
echo "[casbin-node-extensions-review-npm] npm tarballs reviewed outside the source tree: ${#bins[@]}"
echo "[casbin-node-extensions-review-npm] RESULT: PASS"
exit 0
