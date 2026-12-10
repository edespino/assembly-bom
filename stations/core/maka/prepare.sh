#!/usr/bin/env bash
# Prerequisites named by the archive's README.md (line 33) and CONTRIBUTING.md
# (line 30) at commit 05a8f90: Rust stable, Node.js 24+ (CI uses 26), npm,
# just, cargo-nextest, cargo-deny, Python 3, and X11 development libraries on
# Linux. Rust, Node and the cargo tools go under $HOME. Python 3 and the X11
# development packages come from dnf when missing. Java 17 and Maven 3.9 launch
# RAT 0.18. Do not change the image default java.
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

# The one directory a tarball extracted into $1; fails on zero or several.
only_dir() {
  local list
  list=$(find "$1" -mindepth 1 -maxdepth 1 -type d -print) || return 1
  if [[ -z "$list" || "$list" == *$'\n'* ]]; then
    echo "[maka-prepare] ERROR: expected one directory in $1" >&2
    return 1
  fi
  printf '%s\n' "$list"
}

# RAT launcher: Temurin 17 and Maven 3.9.11.
JAVA_HOME_PIN="${HOME}/opt/java-17"
if [[ ! -x "${JAVA_HOME_PIN}/bin/java" ]]; then
  tarball="${HOME}/opt/temurin17.tar.gz"
  install_checked \
    "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz" \
    "$tarball" sha256 \
    "0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4"
  rm -rf "${HOME}/opt/temurin-extract"
  mkdir -p "${HOME}/opt/temurin-extract"
  tar -xzf "$tarball" -C "${HOME}/opt/temurin-extract"
  extracted=$(only_dir "${HOME}/opt/temurin-extract")
  rm -rf "$JAVA_HOME_PIN"
  mv "$extracted" "$JAVA_HOME_PIN"
  rm -rf "${HOME}/opt/temurin-extract" "$tarball"
  echo "[maka-prepare] Installed after launch: Temurin 17 at ${JAVA_HOME_PIN}"
else
  echo "[maka-prepare] Temurin 17 already present: ${JAVA_HOME_PIN}"
fi

MAVEN_HOME="${HOME}/opt/maven"
if [[ ! -x "${MAVEN_HOME}/bin/mvn" ]]; then
  tarball="${HOME}/opt/maven.tgz"
  install_checked \
    "https://archive.apache.org/dist/maven/maven-3/3.9.11/binaries/apache-maven-3.9.11-bin.tar.gz" \
    "$tarball" sha512 \
    "bcfe4fe305c962ace56ac7b5fc7a08b87d5abd8b7e89027ab251069faebee516b0ded8961445d6d91ec1985dfe30f8153268843c89aa392733d1a3ec956c9978"
  rm -rf "${HOME}/opt/maven-extract"
  mkdir -p "${HOME}/opt/maven-extract"
  tar -xzf "$tarball" -C "${HOME}/opt/maven-extract"
  extracted=$(only_dir "${HOME}/opt/maven-extract")
  rm -rf "$MAVEN_HOME"
  mv "$extracted" "$MAVEN_HOME"
  rm -rf "${HOME}/opt/maven-extract" "$tarball"
  echo "[maka-prepare] Installed after launch: Maven 3.9.11 at ${MAVEN_HOME}"
else
  echo "[maka-prepare] Maven already present: ${MAVEN_HOME}"
fi

# Python 3 and the X11 development libraries, from dnf only when missing.
# The X11 names are the Rocky packages for the X11 set the project's
# computer-use dependency list names (scripts/ci/setup.mjs).
dnf_pkgs=(python3 pkgconf-pkg-config libX11-devel libXi-devel libXtst-devel
  libXext-devel libXrandr-devel libXfixes-devel libxkbcommon-devel wayland-devel)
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
echo "[maka-prepare] python3: $(python3 --version 2>&1)"

# Node 26 (README: Node.js 24+, CI uses 26).
NODE_VERSION="26.14.0"
NODE_SHA256="9d71dc178e15eb59247e7acfc863b1ad501d0c8feffbec81ff775d43cfb0e8f1"
NODE_HOME="${HOME}/opt/node-v${NODE_VERSION}"
if [[ ! -x "${NODE_HOME}/bin/node" ]]; then
  tarball="node-v${NODE_VERSION}-linux-x64.tar.xz"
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
  mv "${HOME}/opt/node-v${NODE_VERSION}-linux-x64" "$NODE_HOME"
  rm -rf "$work"
  echo "[maka-prepare] Installed after launch: Node ${NODE_VERSION} at ${NODE_HOME}"
fi
export PATH="${NODE_HOME}/bin:${PATH}"
echo "[maka-prepare] node: $(node --version) npm: $(npm --version)"

# Rust stable through rustup.
if [[ ! -x "${HOME}/.cargo/bin/rustup" ]]; then
  work=$(mktemp -d)
  curl -fsSL -o "$work/rustup-init" https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init
  curl -fsSL -o "$work/rustup-init.sha256" https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init.sha256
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
