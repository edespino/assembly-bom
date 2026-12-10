#!/usr/bin/env bash
# Shared setup for the Apache Toree 0.6.0-incubating stations. Sourced, not run.
# Rejects a foreign NAME before any side effect.
toree_init() {
  TAG="$1"
  NAME="${NAME:?Missing NAME environment variable}"
  if [[ "$NAME" != "toree" ]]; then
    echo "[toree-${TAG}] ERROR: this step is toree-only (NAME=${NAME})" >&2
    exit 1
  fi
  PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
  ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
  PIP_PATH="$PARTS_DIR/${NAME}-pip-artifacts"
  COMPONENT_DIR="$PARTS_DIR/$NAME"
  OUT_DIR="$PARTS_DIR/review-output/$NAME"
  RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
  SRC_ARCHIVE="apache-toree-${RELEASE_VERSION}-incubating-src.tar.gz"
  BIN_ARCHIVE="apache-toree-${RELEASE_VERSION}-incubating-bin.tar.gz"
  # dist/dev subdirectory and sdist file name for each pip package.
  PIP_SUBDIRS=(apache-toree-pip toree-pip)
  PIP_FILES=("apache-toree-${RELEASE_VERSION}-incubating.tar.gz" "toree-${RELEASE_VERSION}-incubating.tar.gz")
  SBT_HOME="$HOME/opt/sbt-1.9.3"
  log() { echo "[toree-${TAG}] $*"; }
}

# JDK 11 from the image. CI runs Java 8 and 11; the dev-list verifiers used 11.
toree_java11() {
  local j
  for j in /usr/lib/jvm/java-11-openjdk /usr/lib/jvm/java-11-openjdk-*; do
    if [[ -x "$j/bin/java" ]]; then
      export JAVA_HOME="$j"
      export PATH="$JAVA_HOME/bin:$SBT_HOME/bin:$PATH"
      return 0
    fi
  done
  echo "[toree] ERROR: no Java 11 under /usr/lib/jvm" >&2
  return 1
}

# The one extracted source tree.
toree_tree() {
  local list
  list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print) || return 1
  if [[ -z "$list" || "$list" == *$'\n'* ]]; then
    echo "[toree] ERROR: expected one tree in $COMPONENT_DIR" >&2
    return 1
  fi
  printf '%s\n' "$list"
}
