#!/usr/bin/env bash
# The project's header checker is license-eye, configured by .licenserc.yaml.
# The signed archive may export-ignore that file. Use the tag clone
# apache-compare-to-tag wrote, and require that clone HEAD equals
# RELEASE_COMMIT. Fail if the config is missing. Do not skip the check.
# This is not a RAT scan.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-license-eye] ERROR: this step is openserverless-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
EYE_BIN="${HOME}/opt/license-eye-0.9.0/license-eye"
out="$PARTS_DIR/review-output/$NAME"
mkdir -p "$out"

if [[ ! -x "$EYE_BIN" ]]; then
  echo "[openserverless-license-eye] ERROR: license-eye missing. Run prepare first."
  exit 1
fi
mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[openserverless-license-eye] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
tag_clone="$out/git-tag"
cfg="$tag_clone/.licenserc.yaml"
if [[ ! -f "$cfg" ]]; then
  echo "[openserverless-license-eye] ERROR: no .licenserc.yaml in the tag clone ($tag_clone)"
  exit 1
fi
clone_head=$(git -C "$tag_clone" rev-parse HEAD)
if [[ "$clone_head" != "${RELEASE_COMMIT:?Missing RELEASE_COMMIT}" ]]; then
  echo "[openserverless-license-eye] ERROR: tag clone is ${clone_head}, not RELEASE_COMMIT"
  exit 1
fi
if [[ -f "$tree/.licenserc.yaml" ]]; then
  echo "[openserverless-license-eye] Archive also has .licenserc.yaml. The check uses the tag copy."
else
  echo "[openserverless-license-eye] The signed archive has no .licenserc.yaml. Config is the tag copy."
fi
echo "[openserverless-license-eye] Config: $cfg at $clone_head"
log="$out/license-eye-header.log"
set +e
(cd "$tree" && "$EYE_BIN" header check -c "$cfg" -v info) 2>&1 | tee "$log"
eye_rc=${PIPESTATUS[0]}
set -e
echo "[openserverless-license-eye] LICENSE_EYE_EXIT: $eye_rc"
grep -E 'Totally checked|valid|invalid|ignored' "$log" | tail -8 | sed 's/^/[openserverless-license-eye] /' || true
if [[ "$eye_rc" -ne 0 ]]; then
  echo "[openserverless-license-eye] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-license-eye] RESULT: PASS"
exit 0
