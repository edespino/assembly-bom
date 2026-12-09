#!/usr/bin/env bash
# Fail if the Category X pass misses a hit, hides a benign label, fails on
# hits, or exits 0 when the scan itself could not run.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
station="$here/apache-category-x-scan.sh"
work=$(mktemp -d)
trap 'chmod -R u+rwx "$work" 2>/dev/null; rm -rf "$work"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

run() {
  NAME=fixture CATX_COMPONENT_DIR="$1" CATX_OUT_DIR="$work/out-$2" bash "$station" > "$work/log-$2" 2>&1
}

# Fixture with hits.
c="$work/hits"
t="$c/proj-1.0-incubating"
mkdir -p "$t/src" "$t/licenses" "$t/website" "$t/rust"
printf '// Licensed to the ASF\nint main(void) { return 0; }\n' > "$t/src/clean.c"
printf 'This file is under the GNU Lesser General Public License v2.1.\n' > "$t/src/lgpl.c"
printf 'Secondary License means the GNU General Public License, Version 2.0.\n' > "$t/licenses/MPL-2.0.txt"
printf 'self_cell\t1.3.0\tApache-2.0 OR GPL-2.0-only\n' > "$t/DEPS.tsv"
printf 'The Software shall be used for Good, not Evil.\n' > "$t/src/json.c"
printf 'Build V8 without its optional LGPL glibc math.\n' > "$t/src/bare.mjs"
printf '[package]\nname = "x"\n' > "$t/rust/Cargo.lock"
cat > "$t/website/package-lock.json" <<'JSON'
{"lockfileVersion": 3, "packages": {
  "": {"name": "site"},
  "node_modules/sharp-libvips": {"version": "1.2.0", "license": "LGPL-3.0-or-later", "optional": true, "dev": true, "os": ["linux"], "cpu": ["x64"]},
  "node_modules/dual": {"version": "2.0.0", "license": "(MIT OR GPL-3.0)"},
  "node_modules/fine": {"version": "1.0.0", "license": "MIT"},
  "node_modules/nolicense": {"version": "0.1.0"}
}}
JSON
ln -s /etc "$t/escape"

run "$c" hits || fail "a tree with hits exited non-zero: $(tail -n 5 "$work/log-hits")"
log="$work/log-hits"
grep -qx 'CATX_SCAN=HITS' "$log" || fail "hits were not reported"
grep -qx 'CATX_TEXT_FILES=6' "$log" || fail "text file count: $(grep CATX_TEXT_FILES "$log")"
grep -qx 'CATX_LOCK_HITS=2' "$log" || fail "lock hit count: $(grep CATX_LOCK_HITS "$log")"
grep -q 'src/lgpl.c:1 \[classify\]' "$log" || fail "LGPL source line not listed for classification"
grep -q 'MPL-2.0.txt:1 \[benign?: MPL-2.0 secondary-license clause\]' "$log" || fail "MPL clause not labelled"
grep -q 'DEPS.tsv:1 \[benign?: dual license with a Category A option\]' "$log" || fail "dual license not labelled"
grep -q 'src/json.c:1 \[classify\]' "$log" || fail "JSON License line not listed"
grep -q 'src/bare.mjs:1 \[classify\]' "$log" || fail "bare LGPL without a version not listed"
grep -qE 'Text pass: [0-9]+ file' "$log" || fail "text pass count is padded"
grep -q 'sharp-libvips 1.2.0 license=LGPL-3.0-or-later flags=dev optional os=linux cpu=x64 \[classify\]' "$log" || fail "LGPL lock entry or its flags missing"
grep -q 'dual 2.0.0 license=(MIT OR GPL-3.0) .*\[benign?: dual license' "$log" || fail "dual lock entry not labelled"
grep -q '1 without a license field' "$log" || fail "missing license field not counted"
grep -q 'proj-1.0-incubating/rust/Cargo.lock' "$log" || fail "Cargo.lock not listed as not read"
grep -q 'clean.c' "$log" && fail "a clean file was listed"
grep -q '1 symlinks not followed' "$log" || fail "symlink count missing"

# Fixture without hits.
c="$work/clean"
mkdir -p "$c/proj-1.0/src"
printf 'Apache License 2.0\n' > "$c/proj-1.0/src/a.c"
run "$c" clean || fail "a clean tree exited non-zero"
grep -qx 'CATX_SCAN=NO_HITS' "$work/log-clean" || fail "clean tree did not report NO_HITS"

# The scan itself fails: no tree, a symlinked tree, an unreadable subtree,
# and a lock file that is not JSON.
mkdir -p "$work/empty"
if run "$work/empty" empty; then fail "an empty component exited 0"; fi

mkdir -p "$work/linked" "$work/real"
ln -s "$work/real" "$work/linked/proj-1.0"
if run "$work/linked" linked; then fail "a symlinked tree exited 0"; fi

if [[ $(id -u) -ne 0 ]]; then
  mkdir -p "$work/locked/proj-1.0/secret"
  printf 'GPL-3.0\n' > "$work/locked/proj-1.0/secret/x.c"
  chmod 000 "$work/locked/proj-1.0/secret"
  if run "$work/locked" locked; then fail "an unreadable subtree exited 0"; fi
  chmod 755 "$work/locked/proj-1.0/secret"
fi

mkdir -p "$work/badlock/proj-1.0"
printf 'not json\n' > "$work/badlock/proj-1.0/package-lock.json"
if run "$work/badlock" badlock; then fail "an unreadable lock file exited 0"; fi

echo "PASS: apache-category-x-scan"
