#!/usr/bin/env bash
# Bundled libraries in each binary archive against that archive's LICENSE
# and NOTICE.
#
# The build's own runtime classpath gives group:artifact:version for every
# dependency: sbt (build.sbt, BUNDLED_SBT_TASK, default
# "export Runtime/fullClasspath") or Maven (pom.xml, package plus
# dependency:build-classpath at runtime scope). BUNDLED_CLASSPATH_FILE, one
# jar path per line, replaces that lookup for any other build tool. A
# dependency is bundled when a jar of the same file name ships in the
# archive, or when its first class entries are inside a shipped jar (an
# assembly or shaded jar). Each bundled dependency is looked up in the
# archive's top-level LICENSE files by artifact id and version.
#
# Prints, per archive:
#   BUNDLED_NOT_IN_LICENSE g:a:v     bundled, artifact id not in LICENSE
#   LICENSE_VERSION_DIFFERS g:a:v    named in LICENSE, not with this version
#   LICENSE_ONLY g:a:v               a g:a:v in LICENSE that no shipped jar bundles
#   UNRESOLVED_GROUP ?:a:v           group not in the path, pom.properties or the cached .pom
#   LICENSE_NOTICE_DIFFER g:a        same coordinate, different version in NOTICE
#   SHIPPED_JAR_NOT_ON_CLASSPATH j   a shipped jar no dependency accounts for
# Each line is a lead to read, not a verdict: a LICENSE may name a library
# by another name, and a library relocated to a new package is not seen.
# LICENSE entries written as group:artifact:version are matched exactly;
# other entries by artifact id and version as whole tokens
# (LICENSE_MATCH_BY_TEXT counts those, the weaker match).
# Exit 0 after a full audit (RESULT: FINDINGS or PASS). Exit 1 when the
# audit could not run or is incomplete: no binary archive, a classpath jar
# missing or unreadable, an unreadable shipped jar, a duplicate member path
# (a directory at a selected file path included), a link or other special
# member at a jar or legal path,
# no LICENSE at the archive root or top directory. A complete classpath with
# no third-party jar is a valid audit. A jar is first party only when its
# coordinates (repository path, pom.properties, cached .pom) name a group in
# BUNDLED_OWN_GROUPS; a jar with no coordinates is audited as UNRESOLVED.
#
# Env: NAME, PARTS_DIR. BUNDLED_SOURCE_DIR (default the one tree under
# $PARTS_DIR/$NAME), BUNDLED_ARTIFACT_DIRS (newline separated, default
# $PARTS_DIR/$NAME-artifacts and $PARTS_DIR/$NAME-*-artifacts),
# BUNDLED_BIN_PATTERNS (default "*-bin.tar.gz *-bin.tgz *-bin.zip"),
# BUNDLED_PRE_CMD (run in the source tree first), BUNDLED_OWN_GROUPS
# (space separated group prefixes to skip, default org.apache.$NAME),
# BUNDLED_PATH (prepended to PATH; a literal $HOME in it is replaced) and
# BUNDLED_JAVA_HOME for the build tool. BUNDLED_SBT_TASK may hold several
# sbt commands separated by ";".
# List it after the build step: it builds or exports from the extracted tree.
set -euo pipefail
IFS=$'\n\t'

NAME="${NAME:?Missing NAME environment variable}"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
OUT="$PARTS_DIR/review-output/$NAME/bundled-licenses"
log() { echo "[bundled-licenses] $*"; }
rm -rf "$OUT"; mkdir -p "$OUT"

src="${BUNDLED_SOURCE_DIR:-}"
if [[ -z "$src" ]]; then
  if ! listing=$(find "$PARTS_DIR/$NAME" -mindepth 1 -maxdepth 1 -type d ! -name 'review-output'); then
    log "ERROR: cannot list $PARTS_DIR/$NAME"
    exit 1
  fi
  mapfile -t trees < <(printf '%s\n' "$listing" | grep . | sort)
  if [[ ${#trees[@]} -ne 1 ]]; then
    log "ERROR: expected one source tree under $PARTS_DIR/$NAME, found ${#trees[@]}"
    exit 1
  fi
  src="${trees[0]}"
fi
if ! src=$(cd "$src" && pwd -P); then
  log "ERROR: source directory not found"
  exit 1
fi

adirs=()
if [[ -n "${BUNDLED_ARTIFACT_DIRS:-}" ]]; then
  while IFS= read -r d; do [[ -n "$d" ]] && adirs+=("$d"); done <<< "$BUNDLED_ARTIFACT_DIRS"
else
  for d in "$PARTS_DIR/$NAME-artifacts" "$PARTS_DIR/$NAME"-*-artifacts; do [[ -d "$d" ]] && adirs+=("$d"); done
fi
IFS=' ' read -r -a pats <<< "${BUNDLED_BIN_PATTERNS:-*-bin.tar.gz *-bin.tgz *-bin.zip}"
bins=()
for d in "${adirs[@]}"; do
  for p in "${pats[@]}"; do
    if ! find "$d" -type f -name "$p" -print0 > "$OUT/bin-list" || ! sort -z "$OUT/bin-list" > "$OUT/bin-list.sorted"; then
      log "ERROR: cannot walk $d"
      exit 1
    fi
    while IFS= read -r -d '' f; do bins+=("$f"); done < "$OUT/bin-list.sorted"
  done
done
if [[ ${#bins[@]} -eq 0 ]]; then
  log "ERROR: no binary archive matching ${pats[*]} under the artifact directories"
  exit 1
fi

if [[ -n "${BUNDLED_PATH:-}" ]]; then export PATH="${BUNDLED_PATH//\$HOME/$HOME}:$PATH"; fi
if [[ -n "${BUNDLED_JAVA_HOME:-}" ]]; then export JAVA_HOME="$BUNDLED_JAVA_HOME" PATH="$BUNDLED_JAVA_HOME/bin:$PATH"; fi

cp_file="$OUT/classpath.txt"
# jarlines <file> <sbt|plain>: the .jar entries of a colon-separated
# classpath dump, sorted and unique, into $cp_file. In sbt output, lines
# that start with "[" are log lines; every other line is a classpath record.
# A relative entry is resolved against the source tree, where the build ran.
# grep exit 1 (no match) is an empty list; any other failure stops the step.
jarlines() {
  local rc=0
  if [[ "$2" == sbt ]]; then
    grep -v '^\[' "$1" > "$OUT/cp-records" || rc=$?
  else
    cp "$1" "$OUT/cp-records" || rc=2
  fi
  if [[ "$rc" -gt 1 ]]; then log "ERROR: cannot read $1"; exit 1; fi
  tr ':' '\n' < "$OUT/cp-records" > "$OUT/cp-split" || { log "ERROR: cannot split $1"; exit 1; }
  awk -v base="$src" 'NF { p = $0; if (p !~ /^\//) p = base "/" p; if (p ~ /\.jar$/) print p }' \
    "$OUT/cp-split" > "$OUT/cp-jars" || { log "ERROR: cannot filter $1"; exit 1; }
  sort -u "$OUT/cp-jars" > "$cp_file" || { log "ERROR: sort failed"; exit 1; }
}
if [[ -n "${BUNDLED_CLASSPATH_FILE:-}" ]]; then
  cp "$BUNDLED_CLASSPATH_FILE" "$cp_file"
  log "CLASSPATH_SOURCE: BUNDLED_CLASSPATH_FILE"
else
  cd "$src"
  if [[ -n "${BUNDLED_PRE_CMD:-}" ]]; then
    bash -c "$BUNDLED_PRE_CMD" > "$OUT/pre-cmd.log" 2>&1 || { log "ERROR: BUNDLED_PRE_CMD failed (see $OUT/pre-cmd.log)"; exit 1; }
  fi
  if [[ -f build.sbt ]]; then
    task="${BUNDLED_SBT_TASK:-export Runtime/fullClasspath}"
    log "CLASSPATH_SOURCE: sbt $task"
    IFS=';' read -r -a tasks <<< "$task"
    sbt -batch -no-colors "${tasks[@]}" > "$OUT/sbt-export.log" 2>&1 || { log "ERROR: sbt export failed (see $OUT/sbt-export.log)"; exit 1; }
    jarlines "$OUT/sbt-export.log" sbt
  elif [[ -f pom.xml ]]; then
    mvn_cmd=mvn; [[ -x ./mvnw ]] && mvn_cmd=./mvnw
    log "CLASSPATH_SOURCE: $mvn_cmd package dependency:build-classpath (runtime)"
    "$mvn_cmd" -B -ntp -DskipTests package org.apache.maven.plugins:maven-dependency-plugin:3.8.1:build-classpath \
      -Dmdep.includeScope=runtime -Dmdep.outputFile=target/bundled-classpath.txt > "$OUT/mvn.log" 2>&1 \
      || { log "ERROR: Maven classpath failed (see $OUT/mvn.log)"; exit 1; }
    if ! find . -path '*/target/bundled-classpath.txt' > "$OUT/mvn-cp-files"; then
      log "ERROR: cannot collect Maven classpath files"; exit 1
    fi
    : > "$OUT/mvn-cp-raw"
    while IFS= read -r f; do
      cat "$f" >> "$OUT/mvn-cp-raw" || { log "ERROR: cannot read $f"; exit 1; }
      echo >> "$OUT/mvn-cp-raw"
    done < "$OUT/mvn-cp-files"
    jarlines "$OUT/mvn-cp-raw" plain
  else
    log "ERROR: no build.sbt or pom.xml in $src; set BUNDLED_CLASSPATH_FILE"
    exit 1
  fi
fi
n=$(grep -c . "$cp_file" || true)
log "CLASSPATH_JARS: $n"
if [[ "$n" -eq 0 ]]; then log "ERROR: empty classpath"; exit 1; fi

python3 -I - "$cp_file" "${BUNDLED_OWN_GROUPS:-org.apache.$NAME}" "$src" "${bins[@]}" <<'PY'
import io, os, re, sys, tarfile, zipfile
import xml.etree.ElementTree as ET
P = "[bundled-licenses]"
cp_file, own = sys.argv[1], sys.argv[2].split()
src_root = os.path.realpath(sys.argv[3])
bins = sys.argv[4:]

def coords(path):
    parts = path.split("/")
    fn = parts[-1]
    for marker in ("repository", "maven2"):
        if marker in parts:
            i = len(parts) - 1 - parts[::-1].index(marker)
            rest = parts[i + 1:]
            if len(rest) >= 4:
                return ".".join(rest[:-3]), rest[-3], rest[-2]
    # Coursier cache of another repository: the repository path before the
    # group is unknown, so the group comes from pom.properties, if any.
    for scheme in ("https", "http"):
        if scheme in parts and len(parts) - parts.index(scheme) >= 6:
            return "?", parts[-3], parts[-2]
    if len(parts) >= 4 and parts[-2] in ("jars", "bundles"):
        g, a = parts[-4], parts[-3]
        v = fn[len(a) + 1:-4] if fn.startswith(a + "-") else "?"
        return g, a, v
    m = re.match(r"(.+?)-(\d[^/]*)\.jar$", fn)
    return ("?", m.group(1), m.group(2)) if m else ("?", fn[:-4], "?")

def probe(path, a):
    """First class entries, and the groupId from pom.properties of artifact a."""
    with zipfile.ZipFile(path) as z:
        all_names = z.namelist()
        names = [n for n in all_names if n.endswith(".class")
                 and not n.startswith("META-INF/") and not n.endswith("module-info.class")]
        group = None
        for n in all_names:
            m = re.match(r"META-INF/maven/([^/]+)/([^/]+)/pom\.properties$", n)
            if m and m.group(2) == a:
                group = m.group(1)
                break
    return names[:3], group

def pom_group(jar):
    """groupId from the .pom the repository cache keeps beside the jar:
    project/groupId, else project/parent/groupId (direct children only)."""
    pom = jar[:-4] + ".pom"
    if not os.path.isfile(pom):
        return None
    try:
        root = ET.parse(pom).getroot()
    except Exception:
        return None
    def child(el, name):
        for c in list(el):
            if isinstance(c.tag, str) and c.tag.rsplit("}", 1)[-1] == name:
                return c
        return None
    for el in (root, child(root, "parent")):
        if el is not None:
            g = child(el, "groupId")
            if g is not None and g.text and g.text.strip() and "${" not in g.text:
                return g.text.strip()
    return None

deps, missing, unreadable, entries_total, first_party = [], 0, [], 0, 0
for line in open(cp_file):
    p = line.strip()
    if not p:
        continue
    entries_total += 1
    if not os.path.isfile(p):
        missing += 1
        print(f"{P} MISSING_CLASSPATH_JAR: {p}")
        continue
    g, a, v = coords(p)
    try:
        pr, pg = probe(p, a)
    except Exception:
        unreadable.append(p)
        continue
    if g == "?" and pg:
        g = pg
    if g == "?":
        g = pom_group(p) or "?"
    if any(g == o or g.startswith(o + ".") for o in own):
        first_party += 1
        continue
    deps.append((g, a, v, os.path.basename(p), pr))
print(f"{P} CLASSPATH_FIRST_PARTY: {first_party}")
print(f"{P} CLASSPATH_DEPENDENCIES: {len(deps)}")
print(f"{P} CLASSPATH_MISSING_FILES: {missing}")
for p in unreadable:
    print(f"{P} UNREADABLE_CLASSPATH_JAR: {p}")
if entries_total == 0 or missing or unreadable:
    print(f"{P} ERROR: " + ("no classpath jars" if entries_total == 0 else "classpath jars missing or unreadable"))
    print(f"{P} RESULT: INCOMPLETE")
    sys.exit(1)

LEGAL = re.compile(r"^(?:[^/]+/)?(LICENSE|NOTICE)[^/]*$")

def members(path):
    """(name, bytes) for root or top-directory LICENSE/NOTICE files and every regular jar member."""
    out, seen, odd = [], [], []
    if path.endswith(".zip"):
        with zipfile.ZipFile(path) as z:
            for info in z.infolist():
                n = info.filename.rstrip("/")
                if not (n.endswith(".jar") or LEGAL.match(n)):
                    continue
                seen.append(n)
                mode = (info.external_attr >> 16) & 0o170000
                if info.is_dir() or mode == 0o040000:
                    continue
                if mode not in (0, 0o100000):
                    odd.append(n)
                    continue
                with z.open(info) as f:
                    out.append((n, f.read()))
    else:
        with tarfile.open(path) as t:
            for m in t:
                n = (m.name[2:] if m.name.startswith("./") else m.name).rstrip("/")
                if not (n.endswith(".jar") or LEGAL.match(n)):
                    continue
                seen.append(n)
                if m.isdir():
                    continue
                if not m.isfile():
                    odd.append(n)
                    continue
                out.append((n, t.extractfile(m).read()))
    return out, seen, odd

def vtok(v):
    return re.compile(r"(?<![0-9A-Za-z.+_-])" + re.escape(v) + r"(?![0-9A-Za-z]|[.+_-][0-9A-Za-z])")

def atok(a):
    return re.compile(r"(?<![0-9A-Za-z_.-])" + re.escape(a) + r"(?![0-9A-Za-z_-])")

GAV = re.compile(r"(?<![A-Za-z0-9_.-])([A-Za-z0-9_.-]+):([A-Za-z0-9_.-]+):(\d(?:[A-Za-z0-9_.+-]*[A-Za-z0-9])?)")

def gavs(text):
    d = {}
    for g, a, v in GAV.findall(text):
        d.setdefault((g, a), set()).add(v)
    return d

total, incomplete = 0, False
for b in bins:
    print(f"{P} ######## {os.path.basename(b)}")
    try:
        mem, seen, odd = members(b)
    except Exception as e:
        print(f"{P} ERROR: cannot read {os.path.basename(b)}: {e}")
        incomplete = True
        continue
    lic_m = [(n, d) for n, d in mem if LEGAL.match(n) and os.path.basename(n).startswith("LICENSE")]
    not_m = [(n, d) for n, d in mem if LEGAL.match(n) and os.path.basename(n).startswith("NOTICE")]
    if not lic_m:
        print(f"{P} ERROR: no LICENSE at the root or top directory of {os.path.basename(b)}")
        incomplete = True
        continue
    lic = "\n".join(d.decode("utf-8", "replace") for _, d in lic_m)
    notice = "\n".join(d.decode("utf-8", "replace") for _, d in not_m)
    print(f"{P} LICENSE_FILES: {' '.join(n for n, _ in lic_m)}")
    for n in sorted({n for n in seen if seen.count(n) > 1}):
        print(f"{P} DUPLICATE_MEMBER: {n}")
        incomplete = True
    for n in sorted(set(odd)):
        print(f"{P} NONREGULAR_MEMBER: {n}")
        incomplete = True
    jars = {n: d for n, d in mem if n.endswith(".jar")}
    entries = {}
    for jn, d in jars.items():
        try:
            entries[jn] = set(zipfile.ZipFile(io.BytesIO(d)).namelist())
        except Exception:
            print(f"{P} UNREADABLE_SHIPPED_JAR: {jn}")
            incomplete = True
    print(f"{P} SHIPPED_JARS: {len(jars)}")
    by_name = {}
    for jn in jars:
        by_name.setdefault(os.path.basename(jn), []).append(jn)
    found, accounted = set(), set()
    for g, a, v, fn, pr in deps:
        inside = [jn for jn, e in entries.items() if pr and any(c in e for c in pr)]
        same = by_name.get(fn, [])
        if not same and not inside:
            continue
        accounted.update(same); accounted.update(inside)
        found.add((g, a, v))
    found = sorted(found)
    print(f"{P} BUNDLED_DEPENDENCIES: {len(found)}")
    lic_gav, not_gav = gavs(lic), gavs(notice)
    lines, by_coord, by_text = [], 0, 0
    for g, a, v in found:
        if g == "?":
            lines.append(f"UNRESOLVED_GROUP ?:{a}:{v}")
        if (g, a) in lic_gav:
            by_coord += 1
            if v not in lic_gav[(g, a)]:
                lines.append(f"LICENSE_VERSION_DIFFERS {g}:{a}:{v} (LICENSE: {','.join(sorted(lic_gav[(g, a)]))})")
            continue
        # Text match ignores coordinates: those name their own group.
        hits = [l for l in GAV.sub(" ", lic).splitlines() if atok(a).search(l)]
        if not hits:
            lines.append(f"BUNDLED_NOT_IN_LICENSE {g}:{a}:{v}")
            continue
        by_text += 1
        if not any(vtok(v).search(l) for l in hits):
            lines.append(f"LICENSE_VERSION_DIFFERS {g}:{a}:{v} (LICENSE: {hits[0].strip()[:120]})")
    print(f"{P} LICENSE_MATCH_BY_COORDINATE: {by_coord}")
    print(f"{P} LICENSE_MATCH_BY_TEXT: {by_text}")
    bundled_gav = set(found)
    for (g, a), vs in sorted(lic_gav.items()):
        for v in sorted(vs):
            if (g, a, v) not in bundled_gav:
                lines.append(f"LICENSE_ONLY {g}:{a}:{v}")
    for (g, a), vs in sorted(not_gav.items()):
        if (g, a) in lic_gav and vs != lic_gav[(g, a)]:
            lines.append(f"LICENSE_NOTICE_DIFFER {g}:{a} NOTICE={','.join(sorted(vs))} LICENSE={','.join(sorted(lic_gav[(g, a)]))}")
    for jn in sorted(jars):
        if jn not in accounted and not any(o.split(".")[-1] in os.path.basename(jn) for o in own):
            lines.append(f"SHIPPED_JAR_NOT_ON_CLASSPATH {jn}")
    for l in lines:
        print(f"{P} {l}")
    print(f"{P} FINDINGS: {len(lines)}")
    total += len(lines)
if incomplete:
    print(f"{P} RESULT: INCOMPLETE")
    sys.exit(1)
print(f"{P} RESULT: {'FINDINGS' if total else 'PASS'}")
PY
