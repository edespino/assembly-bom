#!/usr/bin/env bash
# Fail if the bundled-library audit misses a bundled library absent from
# LICENSE, a wrong version (also an adjacent one such as 1.2 against 1.20),
# a library matched only by jar file name, a LICENSE-only entry, a NOTICE
# version mismatch, a stray shipped jar, or a same-artifact entry of another
# group; flags a clean archive with a root LICENSE; or exits 0 when the
# classpath has no usable jar or a shipped jar is unreadable.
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
with open(os.path.join(work, "cp.txt"), "w") as f:
    for rel, cl in deps.items():
        path = os.path.join(repo, rel); os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "wb").write(zbytes(cl)); f.write(path + "\n")
    f.write(zeta + "\n")
with open(os.path.join(work, "cp-missing.txt"), "w") as f:
    f.write(os.path.join(repo, "com/ex/none/1.0/none-1.0.jar") + "\n")
asm = zbytes(["com/ex/zeta/Z.class", "com/ex/alpha/A.class", "com/ex/beta/B.class", "com/ex/delta/D.class", "com/ex/eps/E.class", "org/apache/p/Core.class"])
def bintar(case, files, top="p-1.0/"):
    d = os.path.join(work, case, "parts", "p-artifacts"); os.makedirs(d, exist_ok=True)
    os.makedirs(os.path.join(work, case, "parts", "p", "p-1.0-src"), exist_ok=True)
    with tarfile.open(os.path.join(d, "p-1.0-bin.tar.gz"), "w:gz") as t:
        for n, data in files.items():
            ti = tarfile.TarInfo(top + n); ti.size = len(data); t.addfile(ti, io.BytesIO(data))
# gamma ships as its own jar file whose classes differ from the dependency's
# probe: only the file name match finds it.
gamma_other = zbytes(["shaded/G2.class"])
bintar("bad", {
  "LICENSE": b"com.ex:alpha:1.0\ncom.ex:gamma:2.9\ncom.ex:onlyhere:1.0\nother.group:eps:1.0\ndelta 1.20 (MIT)\n",
  "NOTICE": b"com.ex:alpha:1.1\n",
  "lib/p-assembly-1.0.jar": asm, "lib/gamma-3.0.jar": gamma_other, "lib/stray-1.0.jar": zbytes(["x/Y.class"]),
  "extra/stray-1.0.jar": zbytes(["x/Z.class"])})
bintar("clean", {
  "LICENSE": b"com.ex:alpha:1.0\ncom.ex:beta:2.0\ncom.ex:gamma:3.0\ncom.ex:delta:1.2\ncom.ex:eps:1.0\ncom.ex:zeta:1.0\n",
  "NOTICE": b"com.ex:alpha:1.0\n",
  "lib/p-assembly-1.0.jar": asm, "lib/gamma-3.0.jar": gamma_other}, top="")
bintar("corrupt", {"LICENSE": b"com.ex:alpha:1.0\n", "lib/p-assembly-1.0.jar": asm, "lib/broken.jar": b"not a zip"})
PY

run() { NAME=p PARTS_DIR="$work/$1/parts" BUNDLED_CLASSPATH_FILE="${2:-$work/cp.txt}" bash "$station" > "$work/log-$1" 2>&1; }
has() { grep -qF -- "$2" "$work/log-$1" || { cat "$work/log-$1"; fail "$1: missing $2"; }; }

run bad || { cat "$work/log-bad"; fail "bad should exit 0"; }
for want in 'BUNDLED_NOT_IN_LICENSE com.ex:beta:2.0' 'LICENSE_VERSION_DIFFERS com.ex:gamma:3.0 (LICENSE: 2.9)' \
            'LICENSE_VERSION_DIFFERS com.ex:delta:1.2' 'BUNDLED_NOT_IN_LICENSE com.ex:eps:1.0' \
            'LICENSE_ONLY com.ex:onlyhere:1.0' 'LICENSE_ONLY other.group:eps:1.0' \
            'LICENSE_NOTICE_DIFFER com.ex:alpha NOTICE=1.1 LICENSE=1.0' \
            'SHIPPED_JAR_NOT_ON_CLASSPATH p-1.0/lib/stray-1.0.jar' 'SHIPPED_JAR_NOT_ON_CLASSPATH p-1.0/extra/stray-1.0.jar' \
            'BUNDLED_DEPENDENCIES: 6' 'RESULT: FINDINGS'; do
  has bad "$want"
done
grep -q 'unused\|p-core\|p-assembly' "$work/log-bad" && { cat "$work/log-bad"; fail "unused, own group or own jar flagged"; }

run clean || { cat "$work/log-clean"; fail "clean should exit 0"; }
has clean 'LICENSE_FILES: LICENSE'; has clean 'BUNDLED_DEPENDENCIES: 6'; has clean 'RESULT: PASS'

if run corrupt; then cat "$work/log-corrupt"; fail "unreadable shipped jar should exit 1"; fi
has corrupt 'UNREADABLE_SHIPPED_JAR: p-1.0/lib/broken.jar'; has corrupt 'RESULT: INCOMPLETE'

if run bad "$work/cp-missing.txt"; then cat "$work/log-bad"; fail "classpath of missing files should exit 1"; fi
has bad 'CLASSPATH_MISSING_FILES: 1'; has bad 'RESULT: INCOMPLETE'

rm "$work/clean/parts/p-artifacts/p-1.0-bin.tar.gz"
if run clean; then cat "$work/log-clean"; fail "no binary archive should exit 1"; fi
has clean 'no binary archive'

echo "apache-bundled-licenses-test: PASS"
