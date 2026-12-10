#!/usr/bin/env bash
# README.md at the tag: "Tests can be run by doing `make test`"
# (sbt compile test, JAVA_OPTS -Xmx4096M). Scala 2.12, Java 11.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init test
toree_java11
tree=$(toree_tree)
mkdir -p "$OUT_DIR"
log "Command: make test (SCALA_VERSION default 2.12), JAVA_HOME=$JAVA_HOME"
set +e
( cd "$tree" && make test ) 2>&1 | tee "$OUT_DIR/test.log"
rc=${PIPESTATUS[0]}
set -e
log "MAKE_TEST_EXIT: $rc"
grep -E 'Total number of tests run|Suites: completed|Tests: succeeded|All tests passed|TESTS FAILED|\[error\] Failed' "$OUT_DIR/test.log" | sed 's/^/[toree-test] summary: /' || true
if [[ "$rc" -ne 0 ]]; then log "RESULT: FAIL"; exit 1; fi
log "RESULT: PASS"
