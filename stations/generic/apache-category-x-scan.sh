#!/usr/bin/env bash
# Category X pass over each extracted source tree.
#
# Lists hits for the reviewer to classify. Hits never fail the step: exit 0
# with hits. A non-zero exit means the scan itself did not run to the end
# (no tree, a symlinked or unreadable tree, a grep error, a lock file that
# could not be read).
#
# Two passes:
#   text: files that name a Category X license, then the matching lines.
#   lock: npm package-lock.json and npm-shrinkwrap.json license fields.
# Other lock and manifest files are listed as not read by this station.
#
# Run it on a fresh extract of the signed archive, before any setup or
# build writes into the tree.
set -euo pipefail
IFS=$'\n\t'

COMPONENT_NAME="${NAME:?Missing NAME environment variable}"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="${CATX_COMPONENT_DIR:-$PARTS_DIR/$COMPONENT_NAME}"
OUT_DIR="${CATX_OUT_DIR:-$PARTS_DIR/review-output/$COMPONENT_NAME/category-x}"
LINES_PER_FILE="${CATX_LINES_PER_FILE:-20}"
PRINT_CAP="${CATX_PRINT_CAP:-200}"
LONG_LINE="${CATX_LONG_LINE:-300}"

P="[apache-category-x-scan]"

# One ERE, case-insensitive. Terms of ASF Category X and source-available
# licenses that ship under a misleading name.
CATX_ERE='general public license|\b(a|l)?gpl\b|\b(a|l)?gpl[ -]?v?[0-9]|\bsspl\b|server side public license|business source license|\bbusl\b|commons clause|noncommercial|non-commercial|cc-by-nc|noderivatives|cc-by-nd|shall be used for good, not evil|binary code license|sleepycat|q public license|microsoft limited public license|amazon software license|java research license|elastic license|confluent community license|redis source available|patents file'

echo "$P ========================================="
echo "$P Category X pass (lists hits; the reviewer classifies)"
echo "$P ========================================="
echo "$P Component: $COMPONENT_NAME"
echo "$P Directory: $COMPONENT_DIR"
echo ""

fail() {
  echo "$P ❌ $*" >&2
  echo "CATX_SCAN=FAILED"
  exit 1
}

[[ -d "$COMPONENT_DIR" ]] || fail "component directory not found: $COMPONENT_DIR"

if ! tops=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -print | sort); then
  fail "could not list $COMPONENT_DIR"
fi
SOURCE_DIRS=()
for t in $tops; do
  if [[ -L "$t" ]]; then
    fail "top-level entry is a symlink: ${t#$COMPONENT_DIR/}"
  fi
  [[ -d "$t" ]] && SOURCE_DIRS+=("$t")
done
[[ ${#SOURCE_DIRS[@]} -gt 0 ]] || fail "no extracted source directories found; run the extract step first"

mkdir -p "$OUT_DIR"

# Label a text hit without hiding it. The reviewer still reads each line.
label_for() {
  local path=$1 line=$2 low base
  low=$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')
  base=${path##*/}
  if [[ "$low" == *"secondary license"* ]]; then
    echo "benign?: MPL-2.0 secondary-license clause"
  elif [[ "$low" =~ (apache-2\.0|apache license|mit|bsd)[^a-z]+or[^a-z] ]] || [[ "$low" =~ [^a-z]or[^a-z]+(apache-2\.0|mit|bsd) ]]; then
    echo "benign?: dual license with a Category A option"
  elif [[ "$low" == *"exception"* ]]; then
    echo "benign?: license exception text"
  elif [[ "$base" =~ ^(LICENSE|LICENCE|COPYING|NOTICE|THIRD[-_]PARTY) ]] || [[ "$path" == */licenses/* ]]; then
    echo "benign?: inside a license or notice text"
  else
    echo "classify"
  fi
}

TOTAL_FILES=0
TOTAL_LINES=0
TOTAL_LOCK=0
PRINTED=0
LOCK_FILES_READ=0
NOT_READ=()

for dir in "${SOURCE_DIRS[@]}"; do
  tree=$(basename "$dir")
  [[ -r "$dir" && -x "$dir" ]] || fail "tree not readable and searchable: $tree"
  text_out="$OUT_DIR/$tree-text.txt"
  lock_out="$OUT_DIR/$tree-lock.txt"
  : > "$text_out"
  : > "$lock_out"

  # An unreadable subdirectory makes find exit non-zero; capture it so the
  # step fails instead of scanning part of the tree.
  if ! nfiles=$(cd "$dir" && find . -type f -print | wc -l); then
    fail "find could not walk $tree"
  fi
  if ! nlinks=$(cd "$dir" && find . -type l -print | wc -l); then
    fail "find could not walk $tree"
  fi

  echo "$P ========================================="
  echo "$P Tree: $tree ($((nfiles)) files, $((nlinks)) symlinks not followed)"
  echo "$P ========================================="

  # Text pass, step 1: list matching files. grep -r does not follow
  # symlinks below the start point. Exit 1 is no match; 2 is an error.
  set +e
  matches=$(cd "$dir" && grep -rIilE -- "$CATX_ERE" . | sort)
  rc=$?
  set -e
  [[ $rc -le 1 ]] || fail "grep failed on $tree (exit $rc)"

  nmatch=0
  [[ -n "$matches" ]] && nmatch=$(( $(printf '%s\n' "$matches" | wc -l) ))
  TOTAL_FILES=$((TOTAL_FILES + nmatch))
  echo "$P Text pass: $nmatch file(s) name a Category X term"

  # Text pass, step 2: the matching lines of each file, capped per file.
  # A long line prints its length and the first match, not the line.
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    rel=${f#./}
    set +e
    hits=$(cd "$dir" && grep -inE -- "$CATX_ERE" "$f")
    rc=$?
    set -e
    [[ $rc -le 1 ]] || fail "grep failed on $tree/$rel (exit $rc)"
    n=$(( $(printf '%s\n' "$hits" | wc -l) ))
    TOTAL_LINES=$((TOTAL_LINES + n))
    printf 'FILE %s (%d line(s))\n' "$rel" "$n" >> "$text_out"
    shown=0
    while IFS= read -r h; do
      [[ $shown -lt $LINES_PER_FILE ]] || break
      num=${h%%:*}
      body=${h#*:}
      label=$(label_for "$rel" "$body")
      if [[ ${#body} -gt $LONG_LINE ]]; then
        m=$(printf '%s' "$body" | grep -oiE -- "$CATX_ERE" | head -n 1 || true)
        body="[long line, ${#body} chars, first match: $m]"
      fi
      printf '  %s:%s [%s] %s\n' "$rel" "$num" "$label" "$body" >> "$text_out"
      shown=$((shown + 1))
    done <<< "$hits"
    [[ $n -le $LINES_PER_FILE ]] || printf '  %s: %d more line(s) not printed\n' "$rel" "$((n - LINES_PER_FILE))" >> "$text_out"
  done <<< "$matches"

  # Lock pass: npm lock files carry a license field per package.
  if ! locks=$(cd "$dir" && find . -type f \( -name package-lock.json -o -name npm-shrinkwrap.json \) ! -path '*/node_modules/*' -print | sort); then
    fail "find could not walk $tree"
  fi
  if ! others=$(cd "$dir" && find . -type f \( -name Cargo.lock -o -name go.sum -o -name pom.xml -o -name yarn.lock -o -name pnpm-lock.yaml -o -name poetry.lock -o -name uv.lock -o -name Gemfile.lock -o -name deny.toml \) ! -path '*/node_modules/*' -print | sort); then
    fail "find could not walk $tree"
  fi
  for o in $others; do NOT_READ+=("$tree/${o#./}"); done

  if [[ -n "$locks" ]]; then
    command -v python3 >/dev/null 2>&1 || fail "python3 not found; the lock pass cannot read $tree's npm lock files"
    for lf in $locks; do
      LOCK_FILES_READ=$((LOCK_FILES_READ + 1))
      if ! res=$(cd "$dir" && python3 -I - "$lf" <<'PY'
import json, re, sys
path = sys.argv[1]
catx = re.compile(r"(^|[^a-z])(a|l)?gpl|sspl|busl|commons.clause|cc-by-n[cd]|json|sleepycat|qpl|ms-lpl|elastic|confluent|redis|non.?commercial", re.I)
cat_a = re.compile(r"apache-2\.0|^mit$|(^|[^a-z])mit([^a-z]|$)|bsd|isc|0bsd|unlicense|cc0", re.I)
with open(path, encoding="utf-8") as fh:
    data = json.load(fh)
pkgs = data.get("packages")
if not isinstance(pkgs, dict):
    print(f"NOTE {path}: lockfileVersion {data.get('lockfileVersion')} has no packages map; license fields not present")
    sys.exit(0)
total = missing = 0
for key, meta in sorted(pkgs.items()):
    if key == "" or not isinstance(meta, dict):
        continue
    total += 1
    lic = meta.get("license")
    if isinstance(lic, dict):
        lic = lic.get("type")
    if not lic:
        missing += 1
        continue
    lic = str(lic)
    if not catx.search(lic):
        continue
    name = key.split("node_modules/")[-1]
    flags = [f for f in ("dev", "optional", "devOptional", "peer") if meta.get(f)]
    for f in ("os", "cpu"):
        if meta.get(f):
            flags.append(f + "=" + ",".join(meta[f]))
    label = "classify"
    if re.search(r"\bor\b", lic, re.I) and cat_a.search(lic):
        label = "benign?: dual license with a Category A option"
    print(f"HIT {path} {name} {meta.get('version', '?')} license={lic} flags={' '.join(flags) or 'none'} [{label}]")
print(f"SUMMARY {path}: {total} package(s), {missing} without a license field")
PY
      ); then
        fail "could not read $tree/${lf#./} as an npm lock file"
      fi
      printf '%s\n' "$res" >> "$lock_out"
      h=$(printf '%s\n' "$res" | grep -c '^HIT ' || true)
      TOTAL_LOCK=$((TOTAL_LOCK + h))
      echo "$P Lock pass: ${lf#./}: $h package(s) with a Category X term"
      printf '%s\n' "$res" | grep '^SUMMARY \|^NOTE ' | sed "s#^#$P   #"
    done
  else
    echo "$P Lock pass: no npm lock file in $tree"
  fi

  # Print the text hits, capped across trees. The full list is in the file.
  echo "$P Text hits ($text_out):"
  while IFS= read -r l; do
    [[ $PRINTED -lt $PRINT_CAP ]] || break
    printf '%s\n' "$l"
    PRINTED=$((PRINTED + 1))
  done < "$text_out"
  echo "$P Lock hits ($lock_out):"
  while IFS= read -r l; do
    [[ $PRINTED -lt $PRINT_CAP ]] || break
    printf '%s\n' "$l"
    PRINTED=$((PRINTED + 1))
  done < <(grep '^HIT ' "$lock_out" || true)
  echo ""
done

if [[ $PRINTED -ge $PRINT_CAP ]]; then
  echo "$P Output capped at $PRINT_CAP lines; read the files under $OUT_DIR"
fi

echo "$P ========================================="
echo "$P Not read by this station (the project's own dependency check comes first):"
if [[ ${#NOT_READ[@]} -eq 0 ]]; then
  echo "$P   none"
else
  for o in "${NOT_READ[@]}"; do echo "$P   $o"; done
fi
echo "$P ========================================="
echo "CATX_TEXT_FILES=$TOTAL_FILES"
echo "CATX_TEXT_LINES=$TOTAL_LINES"
echo "CATX_LOCK_FILES=$LOCK_FILES_READ"
echo "CATX_LOCK_HITS=$TOTAL_LOCK"
if [[ $((TOTAL_FILES + TOTAL_LOCK)) -gt 0 ]]; then
  echo "CATX_SCAN=HITS"
  echo "$P Hits listed. Each one is for the reviewer to classify; this step does not fail on hits."
else
  echo "CATX_SCAN=NO_HITS"
fi
echo "$P Output: $OUT_DIR"
exit 0
