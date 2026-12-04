#!/usr/bin/env bash
# Tools the rocky9 Cloudberry image does not ship, installed under $HOME
# after launch. Do not change the image default java. Do not rebuild the AMI.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-prepare] ERROR: this step is openserverless-only (NAME=${NAME})" >&2
  exit 1
fi

echo "[openserverless-prepare] Component: $NAME"
export PATH="/opt/go/bin:/usr/local/bin:${PATH}"

for cmd in git gpg tar sha512sum sha256sum curl docker go; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[openserverless-prepare] ERROR: $cmd is not on this image"
    exit 1
  fi
  echo "[openserverless-prepare] $cmd: $(command -v "$cmd")"
done
echo "[openserverless-prepare] go: $(go version)"
sudo systemctl enable --now docker
sudo systemctl is-active docker

EYE_BIN="${HOME}/opt/license-eye-0.9.0/license-eye"
EYE_SHA512="b5c65aa94f7aafd43509a86379ca2d82fbcd7856f7a5fdfb2962985ecd99965d7b1e2e7f576df22c981c89c60c352eef7d9ca64966d26437fa41c1cd575dd316"
if [[ -x "$EYE_BIN" ]]; then
  echo "[openserverless-prepare] license-eye already present"
else
  echo "[openserverless-prepare] Building license-eye 0.9.0 from the pinned source tarball"
  work=$(mktemp -d)
  base="https://downloads.apache.org/skywalking/eyes/0.9.0/skywalking-license-eye-0.9.0-src.tgz"
  curl -fsSL -o "$work/src.tgz" "$base"
  curl -fsSL -o "$work/src.tgz.sha512" "${base}.sha512"
  published=$(awk '{print $1}' "$work/src.tgz.sha512")
  actual=$(sha512sum "$work/src.tgz" | awk '{print $1}')
  if [[ "$actual" != "$published" || "$actual" != "$EYE_SHA512" ]]; then
    echo "[openserverless-prepare] ERROR: license-eye source SHA-512 mismatch"
    exit 1
  fi
  echo "[openserverless-prepare] SHA-512 matched the published file and the pinned digest"
  mkdir -p "$work/src" "${HOME}/opt/license-eye-0.9.0"
  tar -xzf "$work/src.tgz" -C "$work/src"
  (cd "$work/src" && CGO_ENABLED=0 go build -o "$EYE_BIN" ./cmd/license-eye)
  rm -rf "$work"
  [[ -x "$EYE_BIN" ]] || { echo "[openserverless-prepare] ERROR: license-eye binary missing"; exit 1; }
fi

TASK_BIN="${HOME}/opt/task/bin/task"
if [[ -x "$TASK_BIN" ]]; then
  echo "[openserverless-prepare] task already present"
else
  echo "[openserverless-prepare] Installing task v3.43.3 with go"
  GOBIN="${HOME}/opt/task/bin" go install github.com/go-task/task/v3/cmd/task@v3.43.3
  [[ -x "$TASK_BIN" ]] || { echo "[openserverless-prepare] ERROR: task binary missing"; exit 1; }
fi
echo "[openserverless-prepare] task: $("$TASK_BIN" --version)"

KIND_BIN="${HOME}/opt/kind/kind"
KIND_SHA256="a6875aaea358acf0ac07786b1a6755d08fd640f4c79b7a2e46681cc13f49a04b"
if [[ -x "$KIND_BIN" ]]; then
  echo "[openserverless-prepare] kind already present"
else
  work=$(mktemp -d)
  curl -fsSL -o "$work/kind" "https://github.com/kubernetes-sigs/kind/releases/download/v0.27.0/kind-linux-amd64"
  actual=$(sha256sum "$work/kind" | awk '{print $1}')
  if [[ "$actual" != "$KIND_SHA256" ]]; then
    echo "[openserverless-prepare] ERROR: kind SHA-256 mismatch"
    exit 1
  fi
  echo "[openserverless-prepare] SHA-256 matched the pinned kind digest"
  mkdir -p "${HOME}/opt/kind"
  install -m 0755 "$work/kind" "$KIND_BIN"
  rm -rf "$work"
fi
echo "[openserverless-prepare] kind: $("$KIND_BIN" version)"
echo "[openserverless-prepare] RESULT: PASS"
exit 0
