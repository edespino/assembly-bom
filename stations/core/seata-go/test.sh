#!/usr/bin/env bash
# Documented local test: go test ./... with Go 1.20.14.
# No -race, no MySQL, no integrate_test.sh.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-test] ERROR: this step is seata-go-only" >&2
  exit 1
fi

export PATH="${HOME}/sdk/go/bin:/opt/go/bin:/usr/local/bin:${PATH}"
got=$(go version 2>/dev/null || true)
need="go version go1.20.14 linux/amd64"
if [[ "$got" != "$need" ]]; then
  echo "[seata-go-test] ERROR: require $need, got: ${got:-missing}"
  exit 1
fi

parts="${PARTS_DIR:-$HOME/bom-parts}"
component="$parts/$NAME"
mapfile -t trees < <(find "$component" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print | sort)
if [[ ${#trees[@]} -ne 1 || -L "${trees[0]}" ]]; then
  echo "[seata-go-test] ERROR: expected one extracted tree"
  exit 1
fi

(cd "${trees[0]}" && go test ./...)
echo "[seata-go-test] RESULT: PASS"
exit 0
