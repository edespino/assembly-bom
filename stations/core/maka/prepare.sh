#!/usr/bin/env bash
# Prerequisites named by the archive README at commit f08655b0: Rust stable,
# Node.js 24+ (CI uses 26), npm, just, and on Linux the X11 development
# libraries. A supported distribution also needs GLib, Pango, and GTK4 to
# attempt the desktop shell. Rust, Node, and the cargo tools go under $HOME.
# The header checker is the project's own script, not RAT, so this step does
# not install a JDK or Maven. Do not change the image default java.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-prepare] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

echo "[maka-prepare] Component: $NAME"
for cmd in git gpg tar sha512sum sha256sum curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[maka-prepare] ERROR: $cmd is not on this image"
    exit 1
  fi
  echo "[maka-prepare] $cmd: $(command -v "$cmd")"
done

default_java=$(command -v java || true)
echo "[maka-prepare] image default java: ${default_java:-missing}"

install_checked() {
  local url=$1 dest=$2 algo=$3 pin=$4
  local work actual
  work=$(mktemp)
  curl -fsSL -o "$work" "$url"
  if [[ "$algo" == "sha256" ]]; then
    actual=$(sha256sum "$work" | awk '{print $1}')
  else
    actual=$(sha512sum "$work" | awk '{print $1}')
  fi
  actual=$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')
  pin=$(printf '%s' "$pin" | tr '[:upper:]' '[:lower:]')
  if [[ "$actual" != "$pin" ]]; then
    echo "[maka-prepare] ERROR: $algo mismatch for $url"
    rm -f "$work"
    exit 1
  fi
  echo "[maka-prepare] $algo matched the pinned digest"
  mkdir -p "$(dirname "$dest")"
  mv "$work" "$dest"
}

# Node and rustup builds are per architecture. The Node digests are the
# SHASUMS256.txt lines for 26.14.0. rustup-init is checked against the
# published sha256 file for that architecture at install time.
arch=$(uname -m)
case "$arch" in
  x86_64)
    node_arch=x64
    rustup_triple=x86_64-unknown-linux-gnu
    node_sha=9d71dc178e15eb59247e7acfc863b1ad501d0c8feffbec81ff775d43cfb0e8f1
    ;;
  aarch64)
    node_arch=arm64
    rustup_triple=aarch64-unknown-linux-gnu
    node_sha=99064162db575e6a4cf77a6c34ea278b41d535808078766ec6ebd833915e872b
    ;;
  *)
    echo "[maka-prepare] ERROR: unsupported architecture ${arch}"
    exit 1
    ;;
esac

# Python 3 and the libraries the README names. Rocky keeps the X11 set
# from the 0.3.0 review and does not gain a newer GTK: the README says
# Rocky 9 cannot build the desktop shell, and that limit is recorded,
# not patched. Debian and Ubuntu get libgtk-4-dev, bubblewrap, libclang,
# and the same X11 set under Debian package names, so the documented
# desktop build can be attempted.
if command -v dnf >/dev/null 2>&1; then
  dnf_pkgs=(python3 pkgconf-pkg-config libatomic libX11-devel libXi-devel
    libXtst-devel libXext-devel libXrandr-devel libXfixes-devel
    libxkbcommon-devel wayland-devel)
  missing=()
  for p in "${dnf_pkgs[@]}"; do
    rpm -q "$p" >/dev/null 2>&1 || missing+=("$p")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "[maka-prepare] dnf install: ${missing[*]}"
    sudo -n dnf install -y "${missing[@]}"
    for p in "${missing[@]}"; do
      echo "[maka-prepare] Installed after launch: $(rpm -q "$p")"
    done
  else
    echo "[maka-prepare] dnf packages already present: ${dnf_pkgs[*]}"
  fi
elif command -v apt-get >/dev/null 2>&1; then
  apt_pkgs=(python3 pkg-config build-essential xz-utils ca-certificates
    libgtk-4-dev bubblewrap libclang-dev
    libx11-dev libxi-dev libxtst-dev libxext-dev libxrandr-dev libxfixes-dev
    libxkbcommon-dev libwayland-dev)
  echo "[maka-prepare] apt install: ${apt_pkgs[*]}"
  sudo -n apt-get update
  sudo -n env DEBIAN_FRONTEND=noninteractive apt-get install -y "${apt_pkgs[@]}"
  echo "[maka-prepare] Installed after launch: apt packages ${apt_pkgs[*]}"
else
  echo "[maka-prepare] ERROR: neither dnf nor apt-get is available"
  exit 1
fi
echo "[maka-prepare] python3: $(python3 --version 2>&1)"

# Node 26 (README: Node.js 24+, CI uses 26).
NODE_VERSION="26.14.0"
NODE_SHA256="$node_sha"
NODE_HOME="${HOME}/opt/node-v${NODE_VERSION}"
if [[ ! -x "${NODE_HOME}/bin/node" ]]; then
  tarball="node-v${NODE_VERSION}-linux-${node_arch}.tar.xz"
  work=$(mktemp -d)
  curl -fsSL -o "$work/$tarball" "https://nodejs.org/dist/v${NODE_VERSION}/${tarball}"
  curl -fsSL -o "$work/SHASUMS256.txt" "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt"
  published=$(awk -v n="$tarball" '$2==n {print $1}' "$work/SHASUMS256.txt")
  actual=$(sha256sum "$work/$tarball" | awk '{print $1}')
  if [[ -z "$published" || "$actual" != "$published" || "$actual" != "$NODE_SHA256" ]]; then
    echo "[maka-prepare] ERROR: Node SHA-256 mismatch"
    exit 1
  fi
  echo "[maka-prepare] Node SHA-256 matched the published file and the pinned digest"
  mkdir -p "${HOME}/opt"
  tar -xJf "$work/$tarball" -C "${HOME}/opt"
  rm -rf "$NODE_HOME"
  mv "${HOME}/opt/node-v${NODE_VERSION}-linux-${node_arch}" "$NODE_HOME"
  rm -rf "$work"
  echo "[maka-prepare] Installed after launch: Node ${NODE_VERSION} at ${NODE_HOME}"
fi
export PATH="${NODE_HOME}/bin:${PATH}"
if ! node_ver=$(node --version 2>&1); then
  echo "[maka-prepare] ERROR: node --version failed: ${node_ver}"
  exit 1
fi
if ! npm_ver=$(npm --version 2>&1); then
  echo "[maka-prepare] ERROR: npm --version failed: ${npm_ver}"
  exit 1
fi
echo "[maka-prepare] node: ${node_ver} npm: ${npm_ver}"

# Rust stable through rustup.
if [[ ! -x "${HOME}/.cargo/bin/rustup" ]]; then
  work=$(mktemp -d)
  curl -fsSL -o "$work/rustup-init" https://static.rust-lang.org/rustup/dist/${rustup_triple}/rustup-init
  curl -fsSL -o "$work/rustup-init.sha256" https://static.rust-lang.org/rustup/dist/${rustup_triple}/rustup-init.sha256
  want=$(awk '{print $1}' "$work/rustup-init.sha256")
  got=$(sha256sum "$work/rustup-init" | awk '{print $1}')
  if [[ -z "$want" || "$want" != "$got" ]]; then
    echo "[maka-prepare] ERROR: rustup-init SHA-256 does not match the published file"
    exit 1
  fi
  echo "[maka-prepare] rustup-init SHA-256 matched the published file"
  chmod +x "$work/rustup-init"
  "$work/rustup-init" -y --no-modify-path --profile minimal --default-toolchain stable
  rm -rf "$work"
  echo "[maka-prepare] Installed after launch: rustup and Rust stable under ${HOME}/.cargo"
fi
export PATH="${HOME}/.cargo/bin:${PATH}"
rustup update stable --no-self-update
echo "[maka-prepare] rustc: $(rustc --version)"
echo "[maka-prepare] cargo: $(cargo --version)"

# just, cargo-nextest, cargo-deny from crates.io.
for tool in just cargo-nextest cargo-deny; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    cargo install --locked "$tool"
    echo "[maka-prepare] Installed after launch: $tool"
  fi
done
just_v=$(just --version)
nextest_v=$(cargo nextest --version 2>&1)
deny_v=$(cargo deny --version 2>&1)
echo "[maka-prepare] just: ${just_v}"
echo "[maka-prepare] cargo-nextest: ${nextest_v%%$'\n'*}"
echo "[maka-prepare] cargo-deny: ${deny_v%%$'\n'*}"

if [[ -n "$default_java" ]]; then
  now=$(command -v java || true)
  if [[ "$now" != "$default_java" ]]; then
    echo "[maka-prepare] ERROR: image default java changed from ${default_java} to ${now}"
    exit 1
  fi
fi
echo "[maka-prepare] RESULT: PASS"
exit 0
