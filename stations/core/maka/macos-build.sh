#!/bin/bash
# macOS build of the signed Maka 0.3.0 source archive. Not a BOM step: the
# lead runs it on a Mac as a separate, empty macOS account (an operator
# exception to the review-host rule), never as the operator.
# Follows the archive's README.md (lines 31 to 48) and CONTRIBUTING.md
# (lines 28 to 38) at commit 05a8f90: Rust stable, Node.js 24+ (CI uses 26),
# npm, just, cargo-nextest, cargo-deny, Python 3, Xcode command line tools;
# `just setup`, `just build --release`, `target/release/maka --version`,
# `just check`. Written for the stock /bin/bash 3.2.
set -euo pipefail

RELEASE_URL="https://releases.apache.org/download/path/maka/0.3.0"
KEYS_URL="https://downloads.apache.org/incubator/maka/KEYS"
ARCHIVE="apache-maka-0.3.0-incubating-src.tar.gz"
NODE_VERSION="26.14.0"
NODE_SHA256="57b68150e469154b550b3c7cc37311c53daeeb8517641d601e40c53e4c8ce26a"
WORK="${HOME}/maka-review"
P="[maka-macos]"

if [[ "$(/usr/bin/uname -s)" != "Darwin" || "$(/usr/bin/uname -m)" != "arm64" ]]; then
  echo "$P ERROR: this script is for macOS on arm64"
  exit 1
fi
# The isolated account is fixed, not caller-supplied, and checked with
# absolute paths before PATH or HOME are trusted.
ISOLATED_USER="makareview"
if [[ "$(/usr/bin/id -u)" -eq 0 || "$(/usr/bin/id -un)" != "$ISOLATED_USER" ]]; then
  echo "$P ERROR: run only as the isolated account ${ISOLATED_USER}"
  exit 1
fi
if [[ "$HOME" != "/Users/${ISOLATED_USER}" ]]; then
  echo "$P ERROR: HOME is not the isolated account's home"
  exit 1
fi
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
for cmd in curl shasum tar xz gpg python3 git xcode-select clang; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "$P ERROR: $cmd not found"
    exit 1
  fi
done
echo "$P OS: $(sw_vers -productName) $(sw_vers -productVersion) $(uname -m)"
echo "$P Xcode: $(xcode-select -p)"
echo "$P clang: $(clang --version | head -1)"
echo "$P python3: $(python3 --version 2>&1)"

rm -rf "$WORK"
mkdir -p "$WORK/artifacts" "$WORK/opt" "$WORK/build"
cd "$WORK/artifacts"
for f in "$ARCHIVE" "$ARCHIVE.asc" "$ARCHIVE.sha512"; do
  curl -fsSL -o "$f" "$RELEASE_URL/$f"
done
curl -fsSL -o KEYS "$KEYS_URL"
shasum -a 512 -c "$ARCHIVE.sha512"
echo "$P SHA512_OK: $ARCHIVE"

export GNUPGHOME="$WORK/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
key_fprs=$(gpg --batch --with-colons --import-options show-only --import KEYS 2>/dev/null | awk -F: '
  $1=="pub" {want=1; next}
  $1=="fpr" && want {print toupper($10); want=0}')
if [[ -z "$key_fprs" ]] || ! gpg --batch --import KEYS >/dev/null 2>&1; then
  echo "$P ERROR: KEYS could not be read or imported"
  exit 1
fi
set +e
status=$(gpg --batch --status-fd 1 --verify "$ARCHIVE.asc" "$ARCHIVE" 2>/dev/null)
verify_rc=$?
set -e
if [[ "$verify_rc" -ne 0 ]]; then
  echo "$P ERROR: gpg --verify exited ${verify_rc}"
  exit 1
fi
set +e
fpr=$(printf '%s\n' "$status" | awk '
  $1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") { bad=1 }
  $1=="[GNUPG:]" && $2=="VALIDSIG" { n++; f=$12; nf=NF }
  END {
    if (bad) exit 3
    if (n!=1) exit 2
    if (nf < 12) exit 4
    if (f !~ /^[0-9A-Fa-f]{40}$/) exit 5
    print toupper(f)
  }')
rc=$?
set -e
if [[ "$rc" -ne 0 || -z "$fpr" ]] || ! printf '%s\n' "$key_fprs" | grep -qx "$fpr"; then
  echo "$P ERROR: no single clean VALIDSIG by a primary key in KEYS (rc $rc)"
  exit 1
fi
echo "$P GPG_GOOD: KEY_SUFFIX ${fpr:24:16}"

# Node 26 for macOS arm64, pinned to the published SHA-256.
cd "$WORK/opt"
tarball="node-v${NODE_VERSION}-darwin-arm64.tar.xz"
curl -fsSL -o "$tarball" "https://nodejs.org/dist/v${NODE_VERSION}/${tarball}"
curl -fsSL -o SHASUMS256.txt "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt"
published=$(awk -v n="$tarball" '$2==n {print $1}' SHASUMS256.txt)
actual=$(shasum -a 256 "$tarball" | awk '{print $1}')
if [[ -z "$published" || "$actual" != "$published" || "$actual" != "$NODE_SHA256" ]]; then
  echo "$P ERROR: Node SHA-256 mismatch"
  exit 1
fi
tar -xJf "$tarball"
export PATH="$WORK/opt/node-v${NODE_VERSION}-darwin-arm64/bin:$PATH"
echo "$P node: $(node --version) npm: $(npm --version)"

# Rust stable through rustup, in this account's home.
export CARGO_HOME="$HOME/.cargo" RUSTUP_HOME="$HOME/.rustup"
if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
  curl -fsSL -o rustup-init https://static.rust-lang.org/rustup/dist/aarch64-apple-darwin/rustup-init
  curl -fsSL -o rustup-init.sha256 https://static.rust-lang.org/rustup/dist/aarch64-apple-darwin/rustup-init.sha256
  want=$(awk '{print $1}' rustup-init.sha256)
  got=$(shasum -a 256 rustup-init | awk '{print $1}')
  if [[ -z "$want" || "$want" != "$got" ]]; then
    echo "$P ERROR: rustup-init SHA-256 does not match the published file"
    exit 1
  fi
  chmod +x rustup-init
  ./rustup-init -y --no-modify-path --profile minimal --default-toolchain stable
fi
export PATH="$CARGO_HOME/bin:$PATH"
rustup update stable --no-self-update
echo "$P rustc: $(rustc --version)"
echo "$P cargo: $(cargo --version)"
for tool in just cargo-nextest cargo-deny; do
  command -v "$tool" >/dev/null 2>&1 || cargo install --locked "$tool"
done
echo "$P just: $(just --version)"
echo "$P cargo-nextest: $(cargo nextest --version 2>&1 | head -1)"
echo "$P cargo-deny: $(cargo deny --version 2>&1 | head -1)"

cd "$WORK/build"
if ! verbose=$(tar -tvzf "$WORK/artifacts/$ARCHIVE"); then
  echo "$P ERROR: cannot list the archive"
  exit 1
fi
set +e
grep -q '^[lh]' <<< "$verbose"
link_rc=$?
set -e
if [[ "$link_rc" -ne 1 ]]; then
  echo "$P ERROR: archive contains link members, or the scan failed (grep exit ${link_rc})"
  exit 1
fi
tar -xzf "$WORK/artifacts/$ARCHIVE"
tree="$WORK/build/apache-maka-0.3.0-incubating"
if [[ -L "$tree" || ! -d "$tree" ]]; then
  echo "$P ERROR: extracted tree not found or is a link"
  exit 1
fi
cd "$tree"
if ! links=$(/usr/bin/find "$tree" \( -type l -o -type f -links +1 \) -print); then
  echo "$P ERROR: find could not walk the extracted tree"
  exit 1
fi
if [[ -n "$links" ]]; then
  echo "$P ERROR: symlink or hard link in the extracted tree"
  exit 1
fi
echo "$P Tree: $(basename "$tree")"

step() {
  local label=$1
  shift
  echo "$P STEP: ${label}"
  echo "$P Command: $*"
  if "$@"; then
    echo "$P STEP_OK: ${label}"
  else
    local rc=$?
    echo "$P STEP_FAIL: ${label} rc=${rc}"
    echo "$P RESULT: FAIL"
    exit 1
  fi
}
step just-setup just setup
step just-build-release just build --release
step maka-version target/release/maka --version
step just-check just check
echo "$P RESULT: PASS"
