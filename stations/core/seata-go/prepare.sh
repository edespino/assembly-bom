#!/usr/bin/env bash
# Go 1.20.14 and license-eye for this component only.
# Both install under $HOME. Do not replace /opt/go. Do not change Java.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-prepare] ERROR: this step is seata-go-only" >&2
  exit 1
fi

if [[ "$(uname -m)" != "x86_64" ]]; then
  echo "[seata-go-prepare] ERROR: this pin is linux/amd64, host is $(uname -m)"
  exit 1
fi

go_bin="${HOME}/sdk/go/bin/go"
need="go version go1.20.14 linux/amd64"
if [[ -x "$go_bin" ]]; then
  got=$("$go_bin" version)
  if [[ "$got" != "$need" ]]; then
    echo "[seata-go-prepare] ERROR: ${HOME}/sdk/go is: $got"
    exit 1
  fi
  echo "[seata-go-prepare] Go 1.20.14 already present"
else
  pin="ff445e48af27f93f66bd949ae060d97991c83e11289009d311f25426258f9c44"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  curl -fsSL -o "$work/go.tgz" "https://go.dev/dl/go1.20.14.linux-amd64.tar.gz"
  actual=$(sha256sum "$work/go.tgz" | awk '{print $1}')
  if [[ "$actual" != "$pin" ]]; then
    echo "[seata-go-prepare] ERROR: Go tarball SHA-256 mismatch"
    exit 1
  fi
  mkdir -p "${HOME}/sdk"
  tar -C "${HOME}/sdk" -xzf "$work/go.tgz"
  got=$("$go_bin" version)
  if [[ "$got" != "$need" ]]; then
    echo "[seata-go-prepare] ERROR: unpacked Go reports: $got"
    exit 1
  fi
  echo "[seata-go-prepare] Unpacked Go 1.20.14 under ${HOME}/sdk/go"
fi

eye="${HOME}/license-eye"
if [[ -x "$eye" ]]; then
  echo "[seata-go-prepare] license-eye already present"
else
  export PATH="${HOME}/sdk/go/bin:${PATH}"
  export GOBIN="${HOME}"
  go install github.com/apache/skywalking-eyes/cmd/license-eye@985866ce7e324454f61e22eb2db2e998db09d6f3
fi
if [[ ! -x "$eye" ]]; then
  echo "[seata-go-prepare] ERROR: ${eye} missing"
  exit 1
fi
echo "[seata-go-prepare] license-eye: $eye"
echo "[seata-go-prepare] RESULT: PASS"
exit 0
