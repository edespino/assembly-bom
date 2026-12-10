#!/usr/bin/env bash
# README.md at the tag: `make build` (Main Toree assembly and the Spark
# monitor plugin), "Do not use sbt directly". Scala 2.12 (Makefile default).
# Java 11 from the image, sbt 1.9.3 launcher from prepare. Prints the built
# jars and their SHA-256 beside the jars in the bin tarball.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init build
toree_java11
tree=$(toree_tree)
mkdir -p "$OUT_DIR"
log "Tree: $tree"
log "Command: make build (SCALA_VERSION default 2.12), JAVA_HOME=$JAVA_HOME"
set +e
( cd "$tree" && make build ) 2>&1 | tee "$OUT_DIR/build.log"
rc=${PIPESTATUS[0]}
set -e
log "MAKE_BUILD_EXIT: $rc"
if [[ "$rc" -ne 0 ]]; then log "RESULT: FAIL"; exit 1; fi
found=0
while IFS= read -r j; do
  [[ -z "$j" ]] && continue
  found=1
  log "BUILT_JAR: ${j#$tree/} $(sha256sum "$j" | awk '{print $1}')"
done < <(find "$tree/target" "$tree/spark-monitor-plugin/target" -maxdepth 2 -name '*assembly*.jar' -type f 2>/dev/null | sort)
if [[ "$found" -ne 1 ]]; then log "ERROR: no assembly jar built"; log "RESULT: FAIL"; exit 1; fi
log "RESULT: PASS"
