#!/usr/bin/env bash
# Node and pnpm are not in the rocky9 Cloudberry image recipe.
# Install them under $HOME after launch. Do not change the AMI.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "casbin-node-extensions" ]]; then
  echo "[casbin-node-extensions-prepare] ERROR: this step is casbin-node-extensions-only (NAME=${NAME})" >&2
  exit 1
fi

echo "[casbin-node-extensions-prepare] Component: $NAME"
for cmd in git gpg tar sha512sum sha256sum curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[casbin-node-extensions-prepare] ERROR: $cmd is not on this image"
    exit 1
  fi
  echo "[casbin-node-extensions-prepare] $cmd: $(command -v "$cmd")"
done

NODE_VERSION="22.23.5"
NODE_SHA256="cdeb8670a0c81f51b4dc4ac61919f9b1ad917b304bf8221eb939570663d240f8"
NODE_HOME="${HOME}/opt/node-v${NODE_VERSION}"
NODE_BIN="${NODE_HOME}/bin"
if [[ -x "${NODE_BIN}/node" ]]; then
  echo "[casbin-node-extensions-prepare] node already present: ${NODE_BIN}/node"
else
  work=$(mktemp -d)
  base="https://nodejs.org/dist/v${NODE_VERSION}"
  tarball="node-v${NODE_VERSION}-linux-x64.tar.xz"
  curl -fsSL -o "$work/$tarball" "${base}/${tarball}"
  curl -fsSL -o "$work/SHASUMS256.txt" "${base}/SHASUMS256.txt"
  published=$(awk -v name="$tarball" '$2==name {print $1}' "$work/SHASUMS256.txt")
  actual=$(sha256sum "$work/$tarball" | awk '{print $1}')
  if [[ -z "$published" || "$actual" != "$published" || "$actual" != "$NODE_SHA256" ]]; then
    echo "[casbin-node-extensions-prepare] ERROR: Node SHA-256 mismatch"
    exit 1
  fi
  echo "[casbin-node-extensions-prepare] SHA-256 matched the published file and the pinned digest"
  mkdir -p "${HOME}/opt"
  tar -xJf "$work/$tarball" -C "${HOME}/opt"
  rm -rf "$NODE_HOME"
  mv "${HOME}/opt/node-v${NODE_VERSION}-linux-x64" "$NODE_HOME"
  rm -rf "$work"
  [[ -x "${NODE_BIN}/node" ]] || { echo "[casbin-node-extensions-prepare] ERROR: node binary missing"; exit 1; }
  echo "[casbin-node-extensions-prepare] Built after launch: Node ${NODE_VERSION}"
fi
export PATH="${NODE_BIN}:/opt/go/bin:/usr/local/bin:${PATH}"
echo "[casbin-node-extensions-prepare] node: $(command -v node) $(node --version)"
corepack enable
corepack prepare pnpm@10.31.0 --activate
echo "[casbin-node-extensions-prepare] pnpm: $(command -v pnpm) $(pnpm --version)"

EYE_BIN="${HOME}/opt/license-eye-0.9.0/license-eye"
EYE_SHA512="b5c65aa94f7aafd43509a86379ca2d82fbcd7856f7a5fdfb2962985ecd99965d7b1e2e7f576df22c981c89c60c352eef7d9ca64966d26437fa41c1cd575dd316"
if [[ -x "$EYE_BIN" ]]; then
  echo "[casbin-node-extensions-prepare] license-eye already present: $EYE_BIN"
else
  command -v go >/dev/null 2>&1 || { echo "[casbin-node-extensions-prepare] ERROR: go not found"; exit 1; }
  echo "[casbin-node-extensions-prepare] Building license-eye 0.9.0 from source with $(go version)"
  work=$(mktemp -d)
  base="https://downloads.apache.org/skywalking/eyes/0.9.0/skywalking-license-eye-0.9.0-src.tgz"
  curl -fsSL -o "$work/src.tgz" "$base"
  curl -fsSL -o "$work/src.tgz.sha512" "${base}.sha512"
  published=$(awk '{print $1}' "$work/src.tgz.sha512")
  actual=$(sha512sum "$work/src.tgz" | awk '{print $1}')
  if [[ "$actual" != "$published" || "$actual" != "$EYE_SHA512" ]]; then
    echo "[casbin-node-extensions-prepare] ERROR: license-eye source SHA-512 mismatch"
    exit 1
  fi
  echo "[casbin-node-extensions-prepare] SHA-512 matched the published file and the pinned digest"
  mkdir -p "$work/src" "${HOME}/opt/license-eye-0.9.0"
  tar -xzf "$work/src.tgz" -C "$work/src"
  (cd "$work/src" && CGO_ENABLED=0 go build -o "$EYE_BIN" ./cmd/license-eye)
  rm -rf "$work"
  [[ -x "$EYE_BIN" ]] || { echo "[casbin-node-extensions-prepare] ERROR: build did not create $EYE_BIN"; exit 1; }
  echo "[casbin-node-extensions-prepare] Built after launch: license-eye 0.9.0"
fi
echo "[casbin-node-extensions-prepare] RESULT: PASS"
exit 0
