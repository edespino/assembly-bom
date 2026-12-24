#!/usr/bin/env bash
# Header check on the fresh extract, before build writes into the tree.
# Two configs. This is not a RAT scan.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-license-eye] ERROR: this step is seata-go-only" >&2
  exit 1
fi

parts="${PARTS_DIR:-$HOME/bom-parts}"
component="$parts/$NAME"
eye="${HOME}/license-eye"
if [[ ! -x "$eye" ]]; then
  echo "[seata-go-license-eye] ERROR: license-eye missing. Run prepare first."
  exit 1
fi

mapfile -t trees < <(find "$component" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print | sort)
if [[ ${#trees[@]} -ne 1 || -L "${trees[0]}" ]]; then
  echo "[seata-go-license-eye] ERROR: expected one extracted tree"
  exit 1
fi
tree="${trees[0]}"
if [[ -L "$tree/.licenserc.yaml" || ! -f "$tree/.licenserc.yaml" ]]; then
  echo "[seata-go-license-eye] ERROR: .licenserc.yaml missing from the extract"
  exit 1
fi
if [[ -L "$tree/.licenserc-go-bsd.yaml" || ! -f "$tree/.licenserc-go-bsd.yaml" ]]; then
  echo "[seata-go-license-eye] ERROR: .licenserc-go-bsd.yaml missing from the extract"
  exit 1
fi

export PATH="${HOME}:${PATH}"
(cd "$tree" && license-eye -v info -c .licenserc.yaml header check)
(cd "$tree" && license-eye -v info -c .licenserc-go-bsd.yaml header check)
echo "[seata-go-license-eye] RESULT: PASS"
exit 0
