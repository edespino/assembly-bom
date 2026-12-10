#!/usr/bin/env bash
# The project's header checker is license-eye, configured by .licenserc.yaml.
# The signed archive may export-ignore that file. Use the tag clone
# apache-compare-to-tag wrote, and require that clone HEAD equals
# RELEASE_COMMIT. Fail if the config is missing. Do not skip the check.
# This is not a RAT scan.
set -euo pipefail
# The tool log is readable by the login user only.
umask 077

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-license-eye] ERROR: this step is openserverless-only" >&2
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
if ! top_list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -print); then
  echo "[openserverless-license-eye] ERROR: cannot list $COMPONENT_DIR"
  exit 1
fi
if [[ -z "$top_list" || "$top_list" == *$'\n'* ]]; then
  echo "[openserverless-license-eye] ERROR: expected one extracted tree"
  exit 1
fi
tree=$top_list
if [[ -L "$tree" || ! -d "$tree" || ! -r "$tree" || ! -x "$tree" ]]; then
  echo "[openserverless-license-eye] ERROR: extracted tree is not a readable directory"
  exit 1
fi
tag_clone="$out/git-tag"
clone_head=$(git -C "$tag_clone" rev-parse --verify 'HEAD^{commit}')
if [[ "$clone_head" != "${RELEASE_COMMIT:?Missing RELEASE_COMMIT}" ]]; then
  echo "[openserverless-license-eye] ERROR: tag clone is ${clone_head}, not RELEASE_COMMIT"
  exit 1
fi
# The config is the committed blob at RELEASE_COMMIT, a regular file, not
# the worktree path.
cfg_mode=$(git -C "$tag_clone" ls-tree "$RELEASE_COMMIT" -- .licenserc.yaml | awk '{print $1}')
if [[ "$cfg_mode" != "100644" && "$cfg_mode" != "100755" ]]; then
  echo "[openserverless-license-eye] ERROR: .licenserc.yaml at RELEASE_COMMIT is not a regular file"
  exit 1
fi
cfg_dir=$(mktemp -d)
trap 'rm -rf "$cfg_dir"' EXIT
cfg="$cfg_dir/licenserc.yaml"
git -C "$tag_clone" show "${RELEASE_COMMIT}:.licenserc.yaml" > "$cfg"
if [[ -f "$tree/.licenserc.yaml" ]]; then
  echo "[openserverless-license-eye] Archive also has .licenserc.yaml. The check uses the tag copy."
else
  echo "[openserverless-license-eye] The signed archive has no .licenserc.yaml. Config is the tag copy."
fi
echo "[openserverless-license-eye] Config: $cfg at $clone_head"
log="$out/license-eye-header.log"
set +e
# Email addresses are replaced before the console and the log see them.
(cd "$tree" && "$EYE_BIN" header check -c "$cfg" -v info) 2>&1 | sed -u -E 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/<address>/g' | tee "$log"
st=("${PIPESTATUS[@]}")
set -e
eye_rc=${st[0]}
if [[ "${st[1]}" -ne 0 || "${st[2]}" -ne 0 ]]; then
  echo "[openserverless-license-eye] ERROR: could not write $log"
  exit 1
fi
echo "[openserverless-license-eye] LICENSE_EYE_EXIT: $eye_rc"
grep -E 'Totally checked|valid|invalid|ignored' "$log" | tail -8 | sed 's/^/[openserverless-license-eye] /' || true
if [[ "$eye_rc" -ne 0 ]]; then
  echo "[openserverless-license-eye] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-license-eye] RESULT: PASS"
exit 0
