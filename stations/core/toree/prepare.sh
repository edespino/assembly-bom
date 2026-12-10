#!/usr/bin/env bash
# README.md at v0.6.0-incubating-rc7: build with make, tests with make test,
# "Do not use sbt directly". project/build.properties pins sbt 1.9.3.
# Installs the sbt 1.9.3 launcher under $HOME (pinned digest). Uses the image
# Java 11; does not change the image default java. No dnf.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init prepare

for cmd in git gpg tar sha512sum sha256sum curl make unzip python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    log "ERROR: $cmd is not on this image"
    exit 1
  fi
  log "$cmd: $(command -v "$cmd")"
done
log "image default java: $(command -v java || echo missing)"
toree_java11
log "JAVA_HOME: $JAVA_HOME"
"$JAVA_HOME/bin/java" -version 2>&1 | sed 's/^/[toree-prepare] java: /'

if [[ ! -x "$SBT_HOME/bin/sbt" ]]; then
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  curl -fsSL -o "$work/sbt.tgz" "https://github.com/sbt/sbt/releases/download/v1.9.3/sbt-1.9.3.tgz"
  actual=$(sha256sum "$work/sbt.tgz" | awk '{print $1}')
  if [[ "$actual" != "9ccf944eccb33c66830ef9ff9d46c3402741cdc6d883251045261db33e748e82" ]]; then
    log "ERROR: sha256 mismatch for sbt-1.9.3.tgz"
    exit 1
  fi
  log "sbt-1.9.3.tgz matched the pinned digest"
  mkdir -p "$work/x"
  tar -xzf "$work/sbt.tgz" -C "$work/x"
  if [[ ! -x "$work/x/sbt/bin/sbt" ]]; then
    log "ERROR: sbt/bin/sbt not in the tarball"
    exit 1
  fi
  rm -rf "$SBT_HOME"
  mkdir -p "$(dirname "$SBT_HOME")"
  mv "$work/x/sbt" "$SBT_HOME"
  log "Installed after launch: sbt 1.9.3 launcher at $SBT_HOME"
else
  log "sbt launcher already present: $SBT_HOME"
fi
log "RESULT: PASS"
