#!/usr/bin/env bash
# Dependency license check after the header check. Uses the license-eye
# binary prepare installed. It may write dist-material inside the tree.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-dependency-license] ERROR: this step is seata-go-only" >&2
  exit 1
fi

parts="${PARTS_DIR:-$HOME/bom-parts}"
component="$parts/$NAME"
if [[ ! -x "${HOME}/license-eye" ]]; then
  echo "[seata-go-dependency-license] ERROR: license-eye missing. Run prepare first."
  exit 1
fi

mapfile -t trees < <(find "$component" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print | sort)
if [[ ${#trees[@]} -ne 1 || -L "${trees[0]}" ]]; then
  echo "[seata-go-dependency-license] ERROR: expected one extracted tree"
  exit 1
fi

export PATH="${HOME}:${PATH}"
(cd "${trees[0]}" && license-eye dependency check -v error)
echo "[seata-go-dependency-license] RESULT: PASS"
exit 0
