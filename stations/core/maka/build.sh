#!/usr/bin/env bash
# Build the signed source archive on this host as the archive's README.md
# (lines 31 to 48) and CONTRIBUTING.md (lines 28 to 36) at commit 05a8f90
# describe: `just setup`, then `just build --release` (README line 47), then
# the CLI version from target/release. The work
# tree is a fresh extract, so the extract the review steps read is not
# touched. Tools come from prepare.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-build] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
archive="$ARTIFACT_PATH/apache-maka-${RELEASE_VERSION}-incubating-src.tar.gz"
work="$PARTS_DIR/${NAME}-build"
export PATH="${HOME}/opt/node-v26.14.0/bin:${HOME}/.cargo/bin:${PATH}"

for cmd in node npm cargo rustc just; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[maka-build] ERROR: $cmd not found; run prepare first"
    exit 1
  fi
done
if [[ ! -f "$archive" || ! -f "${archive}.sha512" ]]; then
  echo "[maka-build] ERROR: source archive or .sha512 not found"
  exit 1
fi

min_free_gb=40
free_gb=$(df -BG --output=avail "$PARTS_DIR" | awk 'NR==2 {gsub("G",""); print $1}')
echo "[maka-build] FREE_GB: ${free_gb} (floor ${min_free_gb}, a judgment)"
if [[ -z "$free_gb" || "$free_gb" -lt "$min_free_gb" ]]; then
  echo "[maka-build] ERROR: less than ${min_free_gb} GB free for the build"
  exit 1
fi

rm -rf "$work"
mkdir -p "$work"
# The same digest check as verify-signatures: the first field of .sha512.
expected=$(awk 'NR==1 {print tolower($1)}' "${archive}.sha512")
actual=$(sha512sum "$archive" | awk '{print $1}')
if [[ -z "$expected" || "$expected" != "$actual" ]]; then
  echo "[maka-build] ERROR: SHA-512 mismatch for $(basename "$archive")"
  exit 1
fi
echo "[maka-build] SHA512_OK: $(basename "$archive")"
tar -xzf "$archive" -C "$work"
mapfile -t trees < <(find "$work" -mindepth 1 -maxdepth 1 -type d -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[maka-build] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
echo "[maka-build] Tree: $tree"
echo "[maka-build] node: $(node --version) npm: $(npm --version)"
echo "[maka-build] rustc: $(rustc --version)"
echo "[maka-build] cargo: $(cargo --version)"
echo "[maka-build] just: $(just --version)"

cd "$tree"
step() {
  local label=$1
  shift
  echo "[maka-build] STEP: ${label}"
  echo "[maka-build] Command: $*"
  if "$@"; then
    echo "[maka-build] STEP_OK: ${label}"
  else
    local rc=$?
    echo "[maka-build] STEP_FAIL: ${label} rc=${rc}"
    echo "[maka-build] RESULT: FAIL"
    exit 1
  fi
}
step just-setup just setup
step just-build-release just build --release
step maka-version target/release/maka --version
echo "[maka-build] RESULT: PASS"
exit 0
