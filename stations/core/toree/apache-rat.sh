#!/usr/bin/env bash
# Header checker: the project's own. Makefile target audit-licenses runs
# etc/tools/check-licenses (RAT 0.12 jar with etc/tools/.rat-excludes);
# .github/workflows/build.yml runs `make audit-licenses`. The script downloads
# the RAT jar into etc/tools and writes target/, so it runs on a copy of the
# fresh extract outside the component tree. Prints the checker's exit, its
# summary line, every "??" line, and the exclude patterns it applied.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init apache-rat
toree_java11
tree=$(toree_tree)
copy="$OUT_DIR/header-check"
rm -rf "$copy"
mkdir -p "$copy"
cp -a "$tree" "$copy/"
ctree="$copy/$(basename "$tree")"
log "Checker: etc/tools/check-licenses (make audit-licenses), on a copy of $tree"
while IFS= read -r p; do
  [[ -z "$p" || "$p" == \#* ]] && continue
  log "RAT_EXCLUDE: $p"
done < "$ctree/etc/tools/.rat-excludes"
set +e
( cd "$ctree" && make audit-licenses ) > "$OUT_DIR/check-licenses.out" 2>&1
rc=$?
set -e
log "CHECK_LICENSES_EXIT: $rc"
tail -n 5 "$OUT_DIR/check-licenses.out" | sed 's/^/[toree-apache-rat] out: /'
if [[ -f "$ctree/target/rat-results.txt" ]]; then
  cp "$ctree/target/rat-results.txt" "$OUT_DIR/rat-results.txt"
  grep -E 'Unknown Licenses|Unapproved|Binaries|Archives|Standards|Generated|Notes|Apache Licensed' "$OUT_DIR/rat-results.txt" | head -n 12 | sed 's/^/[toree-apache-rat] summary: /' || true
  n=$(grep -c -e '??' "$OUT_DIR/rat-results.txt" || true)
  log "UNKNOWN_HEADER_LINES: $n"
  grep -e '??' "$OUT_DIR/rat-results.txt" | head -n 50 | sed 's/^/[toree-apache-rat] unknown: /' || true
else
  log "ERROR: no target/rat-results.txt"
  exit 1
fi
if [[ "$rc" -ne 0 ]]; then log "RESULT: FAIL"; exit 1; fi
log "RESULT: PASS"
