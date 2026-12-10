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
#   LICENSE_NOTICE_DIFFER a          same artifact, different version in NOTICE
#   SHIPPED_JAR_NOT_ON_CLASSPATH j   a shipped jar no dependency accounts for
# Each line is a lead to read, not a verdict: a LICENSE may name a library
# by another name, and a library relocated to a new package is not seen.
# Exit 0 after a full audit (RESULT: FINDINGS or PASS). Exit 1 when the
# audit could not run: no binary archive, no classpath, no LICENSE.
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
  mapfile -t trees < <(find "$PARTS_DIR/$NAME" -mindepth 1 -maxdepth 1 -type d ! -name 'review-output' | sort)
  if [[ ${#trees[@]} -ne 1 ]]; then
    log "ERROR: expected one source tree under $PARTS_DIR/$NAME, found ${#trees[@]}"
    exit 1
  fi
  src="${trees[0]}"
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
    while IFS= read -r -d '' f; do bins+=("$f"); done < <(find "$d" -type f -name "$p" -print0 | sort -z)
  done
done
if [[ ${#bins[@]} -eq 0 ]]; then
  log "ERROR: no binary archive matching ${pats[*]} under the artifact directories"
  exit 1
fi

if [[ -n "${BUNDLED_PATH:-}" ]]; then export PATH="${BUNDLED_PATH//\$HOME/$HOME}:$PATH"; fi
if [[ -n "${BUNDLED_JAVA_HOME:-}" ]]; then export JAVA_HOME="$BUNDLED_JAVA_HOME" PATH="$BUNDLED_JAVA_HOME/bin:$PATH"; fi

cp_file="$OUT/classpath.txt"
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
    grep -E '\.jar(:|$)' "$OUT/sbt-export.log" | tr ':' '\n' | grep '\.jar$' | sort -u > "$cp_file" || true
  elif [[ -f pom.xml ]]; then
    mvn_cmd=mvn; [[ -x ./mvnw ]] && mvn_cmd=./mvnw
    log "CLASSPATH_SOURCE: $mvn_cmd package dependency:build-classpath (runtime)"
    "$mvn_cmd" -B -ntp -DskipTests package org.apache.maven.plugins:maven-dependency-plugin:3.8.1:build-classpath \
      -Dmdep.includeScope=runtime -Dmdep.outputFile=target/bundled-classpath.txt > "$OUT/mvn.log" 2>&1 \
      || { log "ERROR: Maven classpath failed (see $OUT/mvn.log)"; exit 1; }
    find . -path '*/target/bundled-classpath.txt' -exec cat {} + | tr ':' '\n' | grep '\.jar$' | sort -u > "$cp_file" || true
  else
    log "ERROR: no build.sbt or pom.xml in $src; set BUNDLED_CLASSPATH_FILE"
    exit 1
  fi
fi
n=$(grep -c . "$cp_file" || true)
log "CLASSPATH_JARS: $n"
if [[ "$n" -eq 0 ]]; then log "ERROR: empty classpath"; exit 1; fi

python3 -I - "$cp_file" "${BUNDLED_OWN_GROUPS:-org.apache.$NAME}" "${bins[@]}" <<'PY'
import io, os, re, sys, tarfile, zipfile
P = "[bundled-licenses]"
cp_file, own = sys.argv[1], sys.argv[2].split()
bins = sys.argv[3:]

def coords(path):
    parts = path.split("/")
    fn = parts[-1]
    for marker in ("repository", "maven2"):
        if marker in parts:
            i = len(parts) - 1 - parts[::-1].index(marker)
            rest = parts[i + 1:]
            if len(rest) >= 4:
                return ".".join(rest[:-3]), rest[-3], rest[-2]
    if len(parts) >= 4 and parts[-2] in ("jars", "bundles"):
        g, a = parts[-4], parts[-3]
        v = fn[len(a) + 1:-4] if fn.startswith(a + "-") else "?"
        return g, a, v
    m = re.match(r"(.+?)-(\d[^/]*)\.jar$", fn)
    return ("?", m.group(1), m.group(2)) if m else ("?", fn[:-4], "?")

def probe(path):
    try:
        with zipfile.ZipFile(path) as z:
            names = [n for n in z.namelist() if n.endswith(".class")
                     and not n.startswith("META-INF/") and not n.endswith("module-info.class")]
    except Exception:
        return []
    return names[:3]

deps = []
for line in open(cp_file):
    p = line.strip()
    if not p or "/target/" in p or not os.path.isfile(p):
        continue
    g, a, v = coords(p)
    if any(g == o or g.startswith(o + ".") for o in own):
        continue
    deps.append((g, a, v, os.path.basename(p), probe(p)))

def members(path):
    """(name, bytes) for top-level LICENSE/NOTICE files and every jar, read without extracting."""
    out = []
    if path.endswith(".zip"):
        with zipfile.ZipFile(path) as z:
            for n in z.namelist():
                if n.endswith(".jar") or re.match(r"^[^/]+/(LICENSE|NOTICE)[^/]*$", n):
                    out.append((n, z.read(n)))
    else:
        with tarfile.open(path) as t:
            for m in t:
                if m.isfile() and (m.name.endswith(".jar") or re.match(r"^[^/]+/(LICENSE|NOTICE)[^/]*$", m.name)):
                    out.append((m.name, t.extractfile(m).read()))
    return out

GAV = re.compile(r"[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+:\d[A-Za-z0-9_.+-]*")
total = 0
for b in bins:
    print(f"{P} ######## {os.path.basename(b)}")
    mem = members(b)
    lic = "\n".join(d.decode("utf-8", "replace") for n, d in mem if os.path.basename(n).startswith("LICENSE"))
    notice = "\n".join(d.decode("utf-8", "replace") for n, d in mem if os.path.basename(n).startswith("NOTICE"))
    lic_names = [os.path.basename(n) for n, _ in mem if os.path.basename(n).startswith("LICENSE")]
    if not lic:
        print(f"{P} ERROR: no top-level LICENSE in {os.path.basename(b)}")
        sys.exit(1)
    print(f"{P} LICENSE_FILES: {' '.join(lic_names)}")
    jars = {os.path.basename(n): d for n, d in mem if n.endswith(".jar")}
    entries = {}
    for jn, d in jars.items():
        try:
            entries[jn] = set(zipfile.ZipFile(io.BytesIO(d)).namelist())
        except Exception:
            entries[jn] = set()
    print(f"{P} SHIPPED_JARS: {len(jars)}")
    found, accounted, lines = [], set(), []
    for g, a, v, fn, pr in deps:
        inside = [jn for jn, e in entries.items() if pr and any(c in e for c in pr)]
        if fn not in jars and not inside:
            continue
        accounted.add(fn); accounted.update(inside)
        found.append((g, a, v))
    found = sorted(set(found))
    print(f"{P} BUNDLED_DEPENDENCIES: {len(found)}")
    for g, a, v in found:
        hits = [l for l in lic.splitlines() if a in l]
        if not hits:
            lines.append(f"BUNDLED_NOT_IN_LICENSE {g}:{a}:{v}")
        elif not any(v in l for l in hits):
            lines.append(f"LICENSE_VERSION_DIFFERS {g}:{a}:{v} (LICENSE: {hits[0].strip()[:120]})")
    bundled_a = {a for _, a, _ in found}
    for c in sorted(set(GAV.findall(lic))):
        if c.split(":")[1] not in bundled_a:
            lines.append(f"LICENSE_ONLY {c}")
    lic_v = {}
    for c in GAV.findall(lic):
        lic_v.setdefault(c.split(":")[1], set()).add(c.split(":")[2])
    for c in sorted(set(GAV.findall(notice))):
        a, v = c.split(":")[1], c.split(":")[2]
        if a in lic_v and v not in lic_v[a]:
            lines.append(f"LICENSE_NOTICE_DIFFER {a} NOTICE={v} LICENSE={','.join(sorted(lic_v[a]))}")
    for jn in sorted(jars):
        if jn not in accounted and not any(o.split(".")[-1] in jn for o in own):
            lines.append(f"SHIPPED_JAR_NOT_ON_CLASSPATH {jn}")
    for l in lines:
        print(f"{P} {l}")
    print(f"{P} FINDINGS: {len(lines)}")
    total += len(lines)
print(f"{P} RESULT: {'FINDINGS' if total else 'PASS'}")
PY
