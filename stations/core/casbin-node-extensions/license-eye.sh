#!/usr/bin/env bash
# The project's header checker is license-eye, configured by .licenserc.yaml.
# The signed archive export-ignores that file. Use the archive copy when it
# is present. Otherwise use the tag clone apache-compare-to-tag already
# verified, and fail if that config is missing. Do not skip the check.
# This is not the generic RAT scan.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "casbin-node-extensions" ]]; then
  echo "[casbin-node-extensions-license-eye] ERROR: this step is casbin-node-extensions-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
EYE_BIN="${HOME}/opt/license-eye-0.9.0/license-eye"
out="$PARTS_DIR/review-output/$NAME"
mkdir -p "$out"

if [[ ! -x "$EYE_BIN" ]]; then
  echo "[casbin-node-extensions-license-eye] ERROR: license-eye missing. Run prepare first."
  exit 1
fi
mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[casbin-node-extensions-license-eye] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
cfg="$tree/.licenserc.yaml"
if [[ -f "$cfg" ]]; then
  echo "[casbin-node-extensions-license-eye] Config is the archive copy: $cfg"
else
  tag_clone="$out/git-tag"
  cfg="$tag_clone/.licenserc.yaml"
  if [[ ! -f "$cfg" ]]; then
    echo "[casbin-node-extensions-license-eye] ERROR: no .licenserc.yaml in the archive or the tag clone ($tag_clone)"
    exit 1
  fi
  clone_head=$(git -C "$tag_clone" rev-parse HEAD)
  if [[ "$clone_head" != "${RELEASE_COMMIT:?Missing RELEASE_COMMIT}" ]]; then
    echo "[casbin-node-extensions-license-eye] ERROR: tag clone is ${clone_head}, not RELEASE_COMMIT"
    exit 1
  fi
  echo "[casbin-node-extensions-license-eye] The signed archive has no .licenserc.yaml. Config is the tag copy at $RELEASE_COMMIT."
fi
echo "[casbin-node-extensions-license-eye] Config: $cfg"
log="$out/license-eye-header.log"
set +e
(cd "$tree" && "$EYE_BIN" header check -c "$cfg" -v info) 2>&1 | tee "$log"
eye_rc=${PIPESTATUS[0]}
set -e
echo "[casbin-node-extensions-license-eye] LICENSE_EYE_EXIT: $eye_rc"
grep -E 'Totally checked|valid|invalid|ignored' "$log" | tail -5 | sed 's/^/[casbin-node-extensions-license-eye] /' || true
if [[ "$eye_rc" -ne 0 ]]; then
  echo "[casbin-node-extensions-license-eye] RESULT: FAIL"
  exit 1
fi
echo "[casbin-node-extensions-license-eye] RESULT: PASS"
exit 0
