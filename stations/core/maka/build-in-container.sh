#!/usr/bin/env bash
# Runs inside ubuntu:24.04 as root, from build.sh. Not a BOM step.
# Order and commands follow release-compose.yml job verify-archive at the
# vote commit. One departure: `node scripts/ci/setup.mjs native` ends with
# `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`, which a
# container cannot set. The same apt package list is installed directly,
# and each name is checked against the tree's setup.mjs first.
set -euo pipefail

trap 'chown -R "${HOST_UID:-0}:${HOST_GID:-0}" /work 2>/dev/null || true' EXIT

step() {
  local label=$1
  shift
  echo "[maka-build-ct] STEP: ${label}"
  echo "[maka-build-ct] Command: $*"
  if "$@"; then
    echo "[maka-build-ct] STEP_OK: ${label}"
  else
    local rc=$?
    echo "[maka-build-ct] STEP_FAIL: ${label} rc=${rc}"
    exit "$rc"
  fi
}

export DEBIAN_FRONTEND=noninteractive
step apt-base apt-get update
step apt-base-install apt-get install -y --no-install-recommends \
  ca-certificates curl xz-utils git build-essential python3

# scripts/ci/setup.mjs native, MAKA_CI_DEPENDENCIES=headless: shared + headless.
native=(
  clang lld libclang-dev pkg-config libfontconfig1-dev libfreetype6-dev libssl-dev
  at-spi2-core bubblewrap libgtk-4-dev libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-base
  gstreamer1.0-plugins-good xvfb ripgrep libx11-dev libxi-dev libxtst-dev
  libxext-dev libxcb1-dev libxrandr-dev libxfixes-dev libxkbcommon-dev
  libxkbcommon-x11-dev libwayland-dev libvulkan1 mesa-vulkan-drivers
)
for p in "${native[@]}"; do
  if ! grep -q "'${p}'" scripts/ci/setup.mjs; then
    echo "[maka-build-ct] ERROR: package ${p} is not in scripts/ci/setup.mjs"
    exit 1
  fi
done
echo "[maka-build-ct] native package list matches scripts/ci/setup.mjs (${#native[@]} names)"
step apt-native apt-get install -y --no-install-recommends "${native[@]}"

# Node 26, as actions/setup-node node-version "26" in the job.
NODE_VERSION="26.14.0"
NODE_SHA256="9d71dc178e15eb59247e7acfc863b1ad501d0c8feffbec81ff775d43cfb0e8f1"
tarball="node-v${NODE_VERSION}-linux-x64.tar.xz"
curl -fsSL -o "/tmp/${tarball}" "https://nodejs.org/dist/v${NODE_VERSION}/${tarball}"
curl -fsSL -o /tmp/SHASUMS256.txt "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt"
published=$(awk -v n="$tarball" '$2==n {print $1}' /tmp/SHASUMS256.txt)
actual=$(sha256sum "/tmp/${tarball}" | awk '{print $1}')
if [[ -z "$published" || "$actual" != "$published" || "$actual" != "$NODE_SHA256" ]]; then
  echo "[maka-build-ct] ERROR: Node SHA-256 mismatch"
  exit 1
fi
mkdir -p /opt
tar -xJf "/tmp/${tarball}" -C /opt
mv "/opt/node-v${NODE_VERSION}-linux-x64" /opt/node
export PATH="/opt/node/bin:${PATH}"
echo "[maka-build-ct] node: $(node --version) npm: $(npm --version)"

# Rust stable through rustup, as "Update Rust" in the job.
curl -fsSL -o /tmp/rustup-init https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init
curl -fsSL -o /tmp/rustup-init.sha256 https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init.sha256
want=$(awk '{print $1}' /tmp/rustup-init.sha256)
got=$(sha256sum /tmp/rustup-init | awk '{print $1}')
if [[ -z "$want" || "$want" != "$got" ]]; then
  echo "[maka-build-ct] ERROR: rustup-init SHA-256 does not match the published file"
  exit 1
fi
echo "[maka-build-ct] rustup-init SHA-256 matched the published file"
chmod +x /tmp/rustup-init
/tmp/rustup-init -y --no-modify-path --profile minimal --default-toolchain stable
export PATH="${HOME}/.cargo/bin:${PATH}"
step rust-update rustup update stable --no-self-update
step rust-wasm rustup target add wasm32-unknown-unknown
echo "[maka-build-ct] rustc: $(rustc --version)"
echo "[maka-build-ct] cargo: $(cargo --version)"

export CARGO_INCREMENTAL=0
export CARGO_PROFILE_DEV_DEBUG=0
export CARGO_PROFILE_DEV_BUILD_OVERRIDE_DEBUG=0
export MAKA_CI_DEPENDENCIES=headless
export MAKA_CI_ROLE=tooling
step ci-tools node scripts/ci/setup.mjs tools
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="-C link-arg=-fuse-ld=lld"

# The job installs just with taiki-e/install-action. Build it from crates.io.
step just-install cargo install just --locked
echo "[maka-build-ct] just: $(just --version)"

step v8 node scripts/ci/setup.mjs v8
step just-setup just setup
step dependencies-check node scripts/rust/dependencies.mjs check
step notices-check node scripts/ci.mjs check notices
step just-build just build
step maka-version target/debug/maka --version
step website-setup just website-setup
step website-check just website-check
echo "[maka-build-ct] RESULT: PASS"
