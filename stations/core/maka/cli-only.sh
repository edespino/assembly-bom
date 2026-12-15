#!/usr/bin/env bash
# README CLI-only build at commit f08655b0. It is not the documented
# desktop build. Rocky 9 runs this after `just build --release` stops
# on the desktop shell, so the limitation and the CLI result are both
# on the record. Headless hosts add --no-default-features, as the
# README says, to skip the Linux native-desktop feature.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-cli-only] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
work="$PARTS_DIR/${NAME}-build"
export PATH="${HOME}/opt/node-v26.14.0/bin:${HOME}/.cargo/bin:${PATH}"

for cmd in node npm cargo rustc just; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[maka-cli-only] ERROR: $cmd not found; run prepare first"
    exit 1
  fi
done

mapfile -t trees < <(find "$work" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[maka-cli-only] ERROR: no build tree under $work; run build first"
  exit 1
fi
tree="${trees[0]}"
echo "[maka-cli-only] Tree: $tree"
cd "$tree"
if [[ ! -d node_modules ]]; then
  echo "[maka-cli-only] Command: just setup"
  just setup
fi
echo "[maka-cli-only] Command: cargo build --release --locked --no-default-features -p maka-cli -p maka-python-runtime"
set +e
cargo build --release --locked --no-default-features -p maka-cli -p maka-python-runtime
rc=$?
set -e
echo "[maka-cli-only] CARGO_EXIT: $rc"
if [[ "$rc" -ne 0 ]]; then
  echo "[maka-cli-only] RESULT: FAIL"
  exit 1
fi
if [[ -x target/release/maka ]]; then
  echo "[maka-cli-only] Command: target/release/maka --version"
  target/release/maka --version
fi
echo "[maka-cli-only] RESULT: PASS"
exit 0
