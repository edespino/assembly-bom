#!/usr/bin/env bash
# Fail if the bundled-library audit misses a bundled library absent from
# LICENSE, a wrong LICENSE version, a LICENSE-only entry, a NOTICE version
# mismatch or a stray shipped jar; flags a clean archive; or exits 0 when it
# could not run.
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
def jar(path, classes):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\n")
        for c in classes:
            z.writestr(c, b"\xca\xfe\xba\xbe")
deps = {
  "com/ex/alpha/1.0/alpha-1.0.jar": ["com/ex/alpha/A.class"],
  "com/ex/beta/2.0/beta-2.0.jar": ["com/ex/beta/B.class"],
  "com/ex/gamma/3.0/gamma-3.0.jar": ["com/ex/gamma/G.class"],
  "com/ex/unused/9.0/unused-9.0.jar": ["com/ex/unused/U.class"],
  "org/apache/p/p-core/1.0/p-core-1.0.jar": ["org/apache/p/Core.class"],
}
with open(os.path.join(work, "cp.txt"), "w") as f:
    for rel, cl in deps.items():
        jar(os.path.join(repo, rel), cl); f.write(os.path.join(repo, rel) + "\n")
def bintar(case, lic, notice, extra):
    d = os.path.join(work, case, "parts", "p-artifacts"); os.makedirs(d, exist_ok=True)
    os.makedirs(os.path.join(work, case, "parts", "p", "p-1.0-src"), exist_ok=True)
    asm = io.BytesIO()
    with zipfile.ZipFile(asm, "w") as z:
        for c in ["com/ex/alpha/A.class", "com/ex/beta/B.class", "org/apache/p/Core.class"]:
            z.writestr(c, b"x")
    files = {"p-1.0/LICENSE": lic.encode(), "p-1.0/NOTICE": notice.encode(),
             "p-1.0/lib/p-assembly-1.0.jar": asm.getvalue(),
             "p-1.0/lib/gamma-3.0.jar": open(os.path.join(repo, "com/ex/gamma/3.0/gamma-3.0.jar"), "rb").read()}
    for n in extra:
        b = io.BytesIO(); zipfile.ZipFile(b, "w").writestr("x/Y.class", b"y"); files["p-1.0/lib/" + n] = b.getvalue()
    with tarfile.open(os.path.join(d, "p-1.0-bin.tar.gz"), "w:gz") as t:
        for n, data in files.items():
            ti = tarfile.TarInfo(n); ti.size = len(data); t.addfile(ti, io.BytesIO(data))
bintar("bad", "com.ex:alpha:1.0\ncom.ex:gamma:2.9\ncom.ex:onlyhere:1.0\n", "com.ex:alpha:1.1\n", ["stray-1.0.jar"])
bintar("clean", "com.ex:alpha:1.0\ncom.ex:beta:2.0\ncom.ex:gamma:3.0\n", "com.ex:alpha:1.0\n", [])
PY

run() { NAME=p PARTS_DIR="$work/$1/parts" BUNDLED_CLASSPATH_FILE="$work/cp.txt" bash "$station" > "$work/log-$1" 2>&1; }

run bad || { cat "$work/log-bad"; fail "bad should exit 0"; }
for want in 'BUNDLED_NOT_IN_LICENSE com.ex:beta:2.0' 'LICENSE_VERSION_DIFFERS com.ex:gamma:3.0' \
            'LICENSE_ONLY com.ex:onlyhere:1.0' 'LICENSE_NOTICE_DIFFER alpha NOTICE=1.1 LICENSE=1.0' \
            'SHIPPED_JAR_NOT_ON_CLASSPATH stray-1.0.jar' 'BUNDLED_DEPENDENCIES: 3' 'RESULT: FINDINGS'; do
  grep -qF "$want" "$work/log-bad" || { cat "$work/log-bad"; fail "missing: $want"; }
done
grep -q 'unused\|p-core\|p-assembly' "$work/log-bad" && { cat "$work/log-bad"; fail "unused, own group or own jar flagged"; }

run clean || { cat "$work/log-clean"; fail "clean should exit 0"; }
grep -q 'RESULT: PASS' "$work/log-clean" || { cat "$work/log-clean"; fail "clean should pass"; }

rm "$work/clean/parts/p-artifacts/p-1.0-bin.tar.gz"
if run clean; then cat "$work/log-clean"; fail "no binary archive should exit 1"; fi
grep -q 'no binary archive' "$work/log-clean" || fail "no-binary line"

echo "apache-bundled-licenses-test: PASS"
