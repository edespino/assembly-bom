#!/usr/bin/env bash
# Fail if the bundled-library audit misses a bundled library absent from
# LICENSE, a wrong version (also an adjacent one such as 1.2 against 1.20),
# a library matched only by jar file name, a LICENSE-only entry, a NOTICE
# version mismatch, a stray shipped jar, or a same-artifact entry of another
# group; flags a clean archive with a root LICENSE; or exits 0 when the
# classpath has a missing jar, a shipped jar is unreadable, or a member
# path is duplicated or not a regular file; or rejects a classpath of only
# first-party jars; or takes a POM property for the inherited group.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
station="$here/apache-bundled-licenses.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

repo="$work/m2/repository"
python3 -I - "$repo" "$work" <<'PY'
import io, os, sys, tarfile, zipfile
repo, work = sys.argv[1], sys.argv[2]
def zbytes(classes):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\n")
        for c in classes:
            z.writestr(c, b"\xca\xfe\xba\xbe")
    return b.getvalue()
deps = {
  "com/ex/alpha/1.0/alpha-1.0.jar": ["com/ex/alpha/A.class"],
  "com/ex/beta/2.0/beta-2.0.jar": ["com/ex/beta/B.class"],
  "com/ex/gamma/3.0/gamma-3.0.jar": ["com/ex/gamma/G.class"],
  "com/ex/delta/1.2/delta-1.2.jar": ["com/ex/delta/D.class"],
  "com/ex/eps/1.0/eps-1.0.jar": ["com/ex/eps/E.class"],
  "com/ex/unused/9.0/unused-9.0.jar": ["com/ex/unused/U.class"],
  "org/apache/p/p-core/1.0/p-core-1.0.jar": ["org/apache/p/Core.class"],
}
# A coursier cache path from a repository other than Maven Central.
zeta = os.path.join(work, "cache/coursier/v1/https/repo.example.org/releases/com/ex/zeta/1.0/zeta-1.0.jar")
os.makedirs(os.path.dirname(zeta), exist_ok=True)
open(zeta, "wb").write(zbytes(["com/ex/zeta/Z.class"]))
# The group is inherited from the parent; a property named groupId must not be taken.
open(zeta[:-4] + ".pom", "w").write('<project xmlns="http://maven.apache.org/POM/4.0.0"><parent><groupId>com.ex</groupId></parent>'
                                    '<properties><groupId>com.property</groupId></properties><artifactId>zeta</artifactId></project>')
# The same, with no pom.properties and no cached .pom: the group stays unknown.
omega = os.path.join(work, "cache/coursier/v1/https/repo.example.org/releases/com/ex/omega/1.0/omega-1.0.jar")
os.makedirs(os.path.dirname(omega), exist_ok=True)
open(omega, "wb").write(zbytes(["com/ex/omega/O.class"]))
with open(os.path.join(work, "cp.txt"), "w") as f:
    for rel, cl in deps.items():
        path = os.path.join(repo, rel); os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "wb").write(zbytes(cl)); f.write(path + "\n")
    f.write(zeta + "\n")
    f.write(omega + "\n")
with open(os.path.join(work, "cp-mixed.txt"), "w") as f:
    f.write(os.path.join(repo, "com/ex/alpha/1.0/alpha-1.0.jar") + "\n")
    f.write(os.path.join(repo, "com/ex/none/1.0/none-1.0.jar") + "\n")
# First party: a repository jar, a build-output jar, and a jar whose group
# (org.apache.p) is known only from its cached .pom.
tgt = os.path.join(work, "own/parts/p/p-1.0-src/core/target/p-core-1.0.jar")
os.makedirs(os.path.dirname(tgt), exist_ok=True)
with zipfile.ZipFile(tgt, "w") as z:
    z.writestr("org/apache/p/T.class", b"x")
    z.writestr("META-INF/maven/org.apache.p/p-core/pom.properties", "groupId=org.apache.p\nartifactId=p-core\nversion=1.0\n")
# A third-party jar copied into target/dependency, with no Maven metadata.
copied = os.path.join(work, "own/parts/p/p-1.0-src/core/target/dependency/copied-2.0.jar")
os.makedirs(os.path.dirname(copied), exist_ok=True); open(copied, "wb").write(zbytes(["com/copied/C.class"]))
with open(os.path.join(work, "cp-copied.txt"), "w") as f:
    f.write(copied + "\n")
# A relative classpath entry, resolved against the source tree.
rel = os.path.join(work, "own/parts/p/p-1.0-src/lib/rel-3.0.jar")
os.makedirs(os.path.dirname(rel), exist_ok=True); open(rel, "wb").write(zbytes(["com/rel/R.class"]))
ext = os.path.join(work, "cache/coursier/v1/https/repo.example.org/x/org/apache/p/p-ext/1.0/p-ext-1.0.jar")
os.makedirs(os.path.dirname(ext), exist_ok=True); open(ext, "wb").write(zbytes(["org/apache/p/X.class"]))
open(ext[:-4] + ".pom", "w").write("<project><groupId>org.apache.p</groupId><artifactId>p-ext</artifactId></project>")
with open(os.path.join(work, "cp-own.txt"), "w") as f:
    f.write(os.path.join(repo, "org/apache/p/p-core/1.0/p-core-1.0.jar") + "\n" + tgt + "\n" + ext + "\n")
with open(os.path.join(work, "cp-target.txt"), "w") as f:
    f.write(tgt + "\n")
# A dependency whose repository path contains /target/ is not first party.
tdep = os.path.join(repo, "com/target/tlib/1.0/tlib-1.0.jar")
os.makedirs(os.path.dirname(tdep), exist_ok=True); open(tdep, "wb").write(zbytes(["com/target/T.class"]))
with open(os.path.join(work, "cp-tdep.txt"), "w") as f:
    f.write(tdep + "\n")
# A third-party jar in a Maven repository inside the source tree.
intree = os.path.join(work, "own/parts/p/p-1.0-src/.m2/repository/com/ex/intree/1.0/intree-1.0.jar")
os.makedirs(os.path.dirname(intree), exist_ok=True); open(intree, "wb").write(zbytes(["com/ex/intree/I.class"]))
with open(os.path.join(work, "cp-intree.txt"), "w") as f:
    f.write(intree + "\n")
# sbt stub for the build branch: prints the build-output jar as the classpath.
open(os.path.join(work, "own/parts/p/p-1.0-src/build.sbt"), "w").write("// stub\n")
os.makedirs(os.path.join(work, "bin"), exist_ok=True)
stub = os.path.join(work, "bin", "sbt")
open(stub, "w").write("#!/usr/bin/env bash\necho \"[info] Fetching artifacts of p.jar\"\necho \"%s:/nonexistent/classes:lib/rel-3.0.jar\"\n" % tgt)
os.chmod(stub, 0o755)
with open(os.path.join(work, "cp-missing.txt"), "w") as f:
    f.write(os.path.join(repo, "com/ex/none/1.0/none-1.0.jar") + "\n")
asm = zbytes(["com/ex/omega/O.class", "com/ex/zeta/Z.class", "com/ex/alpha/A.class", "com/ex/beta/B.class", "com/ex/delta/D.class", "com/ex/eps/E.class", "org/apache/p/Core.class"])
def bintar(case, files, top="p-1.0/", dup=None):
    d = os.path.join(work, case, "parts", "p-artifacts"); os.makedirs(d, exist_ok=True)
    os.makedirs(os.path.join(work, case, "parts", "p", "p-1.0-src"), exist_ok=True)
    with tarfile.open(os.path.join(d, "p-1.0-bin.tar.gz"), "w:gz") as t:
        dirs = sorted({top + n.rsplit("/", 1)[0] for n in files if "/" in n})
        for dn in dirs:
            ti = tarfile.TarInfo(dn); ti.type = tarfile.DIRTYPE; t.addfile(ti)
        for n, data in list(files.items()) + ([(dup, files[dup])] if dup else []):
            ti = tarfile.TarInfo(top + n); ti.size = len(data); t.addfile(ti, io.BytesIO(data))
# gamma ships as its own jar file whose classes differ from the dependency's
# probe: only the file name match finds it.
gamma_other = zbytes(["shaded/G2.class"])
bintar("bad", {
  "LICENSE": b"com.ex:alpha:1.0\ncom.ex:alpha:0.9\ncom.ex:gamma:2.9\ncom.ex:onlyhere:1.0\ncom.ex:one:7\nother.group:eps:1.0\ndelta 1.20 (MIT)\ndelta 1.2-RC1\nomega 1.0\n",
  "NOTICE": b"com.ex:alpha:1.1\n",
  "lib/p-assembly-1.0.jar": asm, "lib/gamma-3.0.jar": gamma_other, "lib/stray-1.0.jar": zbytes(["x/Y.class"]),
  "extra/stray-1.0.jar": zbytes(["x/Z.class"])})
bintar("clean", {
  "LICENSE": b"com.ex:alpha:1.0\ncom.ex:beta:2.0\ncom.ex:gamma:3.0\ncom.ex:delta:1.2\ncom.ex:eps:1.0\ncom.ex:zeta:1.0\nomega 1.0\n",
  "NOTICE": b"com.ex:alpha:1.0\n",
  "lib/p-assembly-1.0.jar": asm, "lib/gamma-3.0.jar": gamma_other,
  "LICENSES/LICENSE-alpha.txt": b"MIT\n"}, top="")
# The same as a zip, with directory entries for lib/ and LICENSES/.
dz = os.path.join(work, "zipclean", "parts", "p-artifacts"); os.makedirs(dz, exist_ok=True)
os.makedirs(os.path.join(work, "zipclean", "parts", "p", "p-1.0-src"), exist_ok=True)
with zipfile.ZipFile(os.path.join(dz, "p-1.0-bin.zip"), "w") as z:
    z.writestr("p-1.0/lib/", b""); z.writestr("p-1.0/LICENSES/", b"")
    z.writestr("p-1.0/LICENSE", b"com.ex:alpha:1.0\ncom.ex:beta:2.0\ncom.ex:delta:1.2\ncom.ex:eps:1.0\ncom.ex:zeta:1.0\nomega 1.0\n")
    z.writestr("p-1.0/LICENSES/LICENSE-alpha.txt", b"MIT\n")
    z.writestr("p-1.0/lib/p-assembly-1.0.jar", asm)
bintar("dup", {"LICENSE": b"com.ex:alpha:1.0\n", "lib/p-assembly-1.0.jar": asm}, dup="lib/p-assembly-1.0.jar")
bintar("own", {"LICENSE": b"Apache License\n", "lib/p-core-1.0.jar": zbytes(["org/apache/p/Core.class"])})
bintar("intree", {"LICENSE": b"Apache License\n", "lib/p-assembly-1.0.jar": zbytes(["com/ex/intree/I.class"])})
bintar("copied", {"LICENSE": b"Apache License\n", "lib/p-assembly-1.0.jar": zbytes(["com/copied/C.class"])})
os.makedirs(os.path.join(work, "copied/parts/p"), exist_ok=True)
bintar("relcp", {"LICENSE": b"Apache License\n", "lib/p-assembly-1.0.jar": zbytes(["com/rel/R.class", "org/apache/p/T.class"])})
os.makedirs(os.path.join(work, "intree/parts/p"), exist_ok=True)
# A symlink at a jar path that a regular member also uses.
d = os.path.join(work, "odd", "parts", "p-artifacts"); os.makedirs(d, exist_ok=True)
os.makedirs(os.path.join(work, "odd", "parts", "p", "p-1.0-src"), exist_ok=True)
with tarfile.open(os.path.join(d, "p-1.0-bin.tar.gz"), "w:gz") as t:
    for n, data in (("p-1.0/LICENSE", b"com.ex:alpha:1.0\n"), ("p-1.0/lib/p-assembly-1.0.jar", asm)):
        ti = tarfile.TarInfo(n); ti.size = len(data); t.addfile(ti, io.BytesIO(data))
    ti = tarfile.TarInfo("p-1.0/lib/p-assembly-1.0.jar"); ti.type = tarfile.SYMTYPE; ti.linkname = "/etc/passwd"; t.addfile(ti)
bintar("corrupt", {"LICENSE": b"com.ex:alpha:1.0\n", "lib/p-assembly-1.0.jar": asm, "lib/broken.jar": b"not a zip"})
PY

run() { NAME=p PARTS_DIR="$work/$1/parts" BUNDLED_CLASSPATH_FILE="${2:-$work/cp.txt}" bash "$station" > "$work/log-$1" 2>&1; }
has() { grep -qF -- "$2" "$work/log-$1" || { cat "$work/log-$1"; fail "$1: missing $2"; }; }

run bad || { cat "$work/log-bad"; fail "bad should exit 0"; }
for want in 'BUNDLED_NOT_IN_LICENSE com.ex:beta:2.0' 'LICENSE_VERSION_DIFFERS com.ex:gamma:3.0 (LICENSE: 2.9)' \
            'LICENSE_VERSION_DIFFERS com.ex:delta:1.2' 'BUNDLED_NOT_IN_LICENSE com.ex:eps:1.0' \
            'LICENSE_ONLY com.ex:onlyhere:1.0' 'LICENSE_ONLY other.group:eps:1.0' \
            'LICENSE_NOTICE_DIFFER com.ex:alpha NOTICE=1.1 LICENSE=0.9,1.0' \
            'SHIPPED_JAR_NOT_ON_CLASSPATH p-1.0/lib/stray-1.0.jar' 'SHIPPED_JAR_NOT_ON_CLASSPATH p-1.0/extra/stray-1.0.jar' \
            'LICENSE_ONLY com.ex:alpha:0.9' 'LICENSE_ONLY com.ex:one:7' 'UNRESOLVED_GROUP ?:omega:1.0' \
            'BUNDLED_DEPENDENCIES: 7' 'RESULT: FINDINGS'; do
  has bad "$want"
done
grep -q 'unused\|p-core\|p-assembly' "$work/log-bad" && { cat "$work/log-bad"; fail "unused, own group or own jar flagged"; }

run clean || { cat "$work/log-clean"; fail "clean should exit 0"; }
has clean 'LICENSE_FILES: LICENSE'; has clean 'BUNDLED_DEPENDENCIES: 7'; has clean 'LICENSE_MATCH_BY_COORDINATE: 6'
# The one finding left on the clean archive is the unknown group of omega.
has clean 'UNRESOLVED_GROUP ?:omega:1.0'; has clean 'FINDINGS: 1'
grep -q 'NONREGULAR_MEMBER\|DUPLICATE_MEMBER' "$work/log-clean" && { cat "$work/log-clean"; fail "LICENSES directory flagged"; }

if run corrupt; then cat "$work/log-corrupt"; fail "unreadable shipped jar should exit 1"; fi
has corrupt 'UNREADABLE_SHIPPED_JAR: p-1.0/lib/broken.jar'; has corrupt 'RESULT: INCOMPLETE'

grep -q 'LICENSE_ONLY com.ex:zeta' "$work/log-clean" && fail "zeta group from the cached pom not used"

# 1.2 must not match "1.2-RC1": with "1.20" also wrong, delta stays a mismatch.
grep -q 'LICENSE_VERSION_DIFFERS com.ex:delta:1.2 (LICENSE: delta 1.20 (MIT))' "$work/log-bad" || { cat "$work/log-bad"; fail "delta 1.2-RC1 accepted"; }

run zipclean || { cat "$work/log-zipclean"; fail "zip with directory entries should exit 0"; }
grep -q 'NONREGULAR_MEMBER\|DUPLICATE_MEMBER' "$work/log-zipclean" && { cat "$work/log-zipclean"; fail "zip directories flagged"; }
has zipclean 'BUNDLED_DEPENDENCIES: 6'

if run dup; then cat "$work/log-dup"; fail "duplicate member should exit 1"; fi
has dup 'DUPLICATE_MEMBER: p-1.0/lib/p-assembly-1.0.jar'

run own "$work/cp-own.txt" || { cat "$work/log-own"; fail "first-party-only classpath should be a valid audit"; }
has own 'CLASSPATH_DEPENDENCIES: 0'; has own 'CLASSPATH_FIRST_PARTY: 3'; has own 'RESULT: PASS'
run own "$work/cp-target.txt" || { cat "$work/log-own"; fail "build-output-only classpath should be a valid audit"; }
has own 'CLASSPATH_FIRST_PARTY: 1'; has own 'RESULT: PASS'
run own "$work/cp-tdep.txt" || { cat "$work/log-own"; fail "tdep run"; }
has own 'CLASSPATH_FIRST_PARTY: 0'; has own 'CLASSPATH_DEPENDENCIES: 1'

# In-tree repository jar: resolved and audited, not first party.
NAME=p PARTS_DIR="$work/intree/parts" BUNDLED_SOURCE_DIR="$work/own/parts/p/p-1.0-src" BUNDLED_CLASSPATH_FILE="$work/cp-intree.txt" \
  bash "$station" > "$work/log-intree" 2>&1 || { cat "$work/log-intree"; fail "intree run"; }
has intree 'CLASSPATH_FIRST_PARTY: 0'; has intree 'BUNDLED_NOT_IN_LICENSE com.ex:intree:1.0'

# A copied third-party jar with no metadata in target/: audited, not first party.
NAME=p PARTS_DIR="$work/copied/parts" BUNDLED_SOURCE_DIR="$work/own/parts/p/p-1.0-src" BUNDLED_CLASSPATH_FILE="$work/cp-copied.txt" \
  bash "$station" > "$work/log-copied" 2>&1 || { cat "$work/log-copied"; fail "copied run"; }
has copied 'CLASSPATH_FIRST_PARTY: 0'; has copied 'UNRESOLVED_GROUP ?:copied:2.0'; has copied 'BUNDLED_NOT_IN_LICENSE ?:copied:2.0'

# Relative BUNDLED_SOURCE_DIR through the sbt branch, with a log line and a
# relative classpath entry: the project jar (pom.properties) is first party,
# the relative jar is resolved against the tree and audited.
(cd "$work/relcp/parts" && rm -rf p/p-1.0-src && ln -s "$work/own/parts/p/p-1.0-src" p/p-1.0-src && \
  NAME=p PARTS_DIR="$work/relcp/parts" BUNDLED_SOURCE_DIR=p/p-1.0-src BUNDLED_PATH="$work/bin" \
  bash "$station") > "$work/log-rel" 2>&1 || { cat "$work/log-rel"; fail "relative source dir run"; }
has rel 'CLASSPATH_SOURCE: sbt'; has rel 'CLASSPATH_JARS: 2'; has rel 'CLASSPATH_FIRST_PARTY: 1'
has rel 'UNRESOLVED_GROUP ?:rel:3.0'; has rel 'BUNDLED_NOT_IN_LICENSE ?:rel:3.0'

if run odd; then cat "$work/log-odd"; fail "symlink at a jar path should exit 1"; fi
has odd 'DUPLICATE_MEMBER: p-1.0/lib/p-assembly-1.0.jar'; has odd 'NONREGULAR_MEMBER: p-1.0/lib/p-assembly-1.0.jar'

if run bad "$work/cp-mixed.txt"; then cat "$work/log-bad"; fail "mixed classpath with a missing jar should exit 1"; fi
has bad 'MISSING_CLASSPATH_JAR:'; has bad 'RESULT: INCOMPLETE'

if run bad "$work/cp-missing.txt"; then cat "$work/log-bad"; fail "classpath of missing files should exit 1"; fi
has bad 'CLASSPATH_MISSING_FILES: 1'; has bad 'RESULT: INCOMPLETE'

rm "$work/clean/parts/p-artifacts/p-1.0-bin.tar.gz"
if run clean; then cat "$work/log-clean"; fail "no binary archive should exit 1"; fi
has clean 'no binary archive'

echo "apache-bundled-licenses-test: PASS"
