#!/usr/bin/env bash
# Documented build: go build -v ./... with Go 1.20.14.
# Generic build is not this step. The tag has no Makefile.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-build] ERROR: this step is seata-go-only" >&2
  exit 1
fi

export PATH="${HOME}/sdk/go/bin:/opt/go/bin:/usr/local/bin:${PATH}"
got=$(go version 2>/dev/null || true)
need="go version go1.20.14 linux/amd64"
if [[ "$got" != "$need" ]]; then
  echo "[seata-go-build] ERROR: require $need, got: ${got:-missing}"
  exit 1
fi

parts="${PARTS_DIR:-$HOME/bom-parts}"
component="$parts/$NAME"
mapfile -t trees < <(find "$component" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print | sort)
if [[ ${#trees[@]} -ne 1 || -L "${trees[0]}" ]]; then
  echo "[seata-go-build] ERROR: expected one extracted tree"
  exit 1
fi

(cd "${trees[0]}" && go build -v ./...)
echo "[seata-go-build] RESULT: PASS"
exit 0
