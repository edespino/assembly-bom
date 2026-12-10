#!/usr/bin/env bash
# Review the Maven staging repository a vote links (STAGING_URL).
#
# Walks the repository listing under STAGING_URL. Every checksum file listed
# (.md5 .sha1 .sha256 .sha512) is verified against its target, including
# checksums of .asc files; a checksum or .asc with no listed target is an
# orphan. Every artifact needs an .asc, verified against KEYS in a fresh
# keyring with the policy of apache-key-policy, applied per signature: the
# signing key RSA of at least 2048 bits, no MD5 or SHA-1 digest.
# maven-metadata.xml, maven-metadata-<id>.xml and archetype-catalog.xml,
# which the repository writes
# itself, need no .asc; one that has an .asc is verified.
#
# Checksum types: https://infra.apache.org/release-distribution.html#sigs-and-sums
# says "For new releases, PMCs must supply SHA-256 and/or SHA-512 and should
# not supply MD5 or SHA-1." Artifacts (not metadata, not .asc) with neither
# .sha256 nor .sha512, and their .md5 or .sha1 files, are printed as CHECKSUM_POLICY: FINDING. Nexus writes
# .md5 and .sha1 itself; whether a finding changes the vote is the
# reviewer's call, so this line does not change the exit.
#
# Exit 1: an orphan sidecar, a missing .asc, a signature that does not verify, a checksum that
# does not match, a key or digest that fails the policy, or a listing with
# no artifacts. Exit 0 with "STAGING: none" when STAGING_URL is unset.
# Each artifact is streamed to a temporary file and deleted after its checks.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ -z "${STAGING_URL:-}" ]]; then
  echo "[staging-review] STAGING_URL not set"
  echo "[staging-review] STAGING: none"
  exit 0
fi
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
case "$KEYS_URL" in
  file://*) cp "${KEYS_URL#file://}" "$work/KEYS" ;;
  *) curl -fsSL -o "$work/KEYS" "$KEYS_URL" ;;
esac
gpg --batch --import "$work/KEYS" >/dev/null 2>&1 || true

python3 -I - "$STAGING_URL" "$work" <<'PY'
import hashlib, os, re, subprocess, sys, urllib.request
from html.parser import HTMLParser
from urllib.parse import urljoin, urlparse

base = sys.argv[1].rstrip("/") + "/"
work = sys.argv[2]
P = "[staging-review]"
SIDE = (".asc", ".md5", ".sha1", ".sha256", ".sha512")
UA = {"User-Agent": "assembly-bom-review/1.0"}

class Links(HTMLParser):
    def __init__(self):
        super().__init__(); self.hrefs = []
    def handle_starttag(self, tag, attrs):
        if tag == "a":
            for k, v in attrs:
                if k == "href" and v:
                    self.hrefs.append(v)

def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=180) as r:
        return r.read()

def walk():
    files, todo, seen = [], [base], set()
    while todo:
        cur = todo.pop()
        if cur in seen:
            continue
        seen.add(cur)
        p = Links(); p.feed(get(cur).decode("utf-8", "replace"))
        for h in p.hrefs:
            if h.startswith("?") or h.startswith("#"):
                continue
            u = urljoin(cur, h)
            if urlparse(u).netloc != urlparse(base).netloc or not u.startswith(base) or u == cur:
                continue
            (todo if u.endswith("/") else files).append(u)
    return sorted(set(files))

def algo_name(a):
    return {"1": "RSA", "2": "RSA", "3": "RSA", "16": "ElGamal", "17": "DSA", "18": "ECDH", "19": "ECDSA", "22": "EdDSA"}.get(a, "algo-" + a)

def digest_name(d):
    return {"1": "MD5", "2": "SHA-1", "3": "RIPEMD-160", "8": "SHA-256", "9": "SHA-384", "10": "SHA-512", "11": "SHA-224"}.get(d, "digest-" + d)

def verify_sig(path, asc):
    """Return ((signing fpr, primary fpr, algo, size, digest), None) or (None, reason)."""
    proc = subprocess.run(["gpg", "--batch", "--status-fd", "1", "--verify", asc, path],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    # Status records end at LF bytes only; a UID can hold other line breaks.
    rows = [l.split(b" ") for l in proc.stdout.split(b"\n")]
    bad = [r[1].decode() for r in rows if len(r) > 1 and r[0] == b"[GNUPG:]" and r[1] in BAD]
    if bad:
        return None, bad[0]
    if proc.returncode != 0:
        return None, "gpg exit %d" % proc.returncode
    vs = [[x.decode("ascii", "replace") for x in r] for r in rows if len(r) > 1 and r[0] == b"[GNUPG:]" and r[1] == b"VALIDSIG"]
    if len(vs) != 1 or len(vs[0]) < 12 or not re.fullmatch(r"[0-9A-F]{40}", vs[0][11]):
        return None, "VALIDSIG lines: %d" % len(vs)
    sub, halgo, primary = vs[0][2], vs[0][9], vs[0][11]
    lk = subprocess.run(["gpg", "--batch", "--with-colons", "--fixed-list-mode", "--list-keys", primary],
                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    size = algo = None
    cur = None
    for l in lk.stdout.splitlines():
        f = l.split(":")
        if f[0] in ("pub", "sub"):
            cur = (f[2], f[3])
        elif f[0] == "fpr" and cur and len(f) > 9 and f[9] == sub:
            size, algo = cur
            break
    if size is None:
        return None, "signing key not in KEYS"
    return (sub, primary, algo, int(size), halgo), None

BAD = (b"BADSIG", b"ERRSIG", b"EXPKEYSIG", b"REVKEYSIG", b"EXPSIG")
SUMS = (".md5", ".sha1", ".sha256", ".sha512")
META = re.compile(r"^(maven-metadata(-[A-Za-z0-9_.-]+)?\.xml|archetype-catalog\.xml)$")

def kind(u):
    n = u.rsplit("/", 1)[-1]
    if n.endswith(".asc"):
        return "sig"
    if META.match(n):
        return "meta"
    return "artifact"

files = walk()
fset = set(files)
targets = [u for u in files if not u.endswith(SUMS)]
tset = set(targets)
arts = [u for u in targets if kind(u) == "artifact"]
count = {s: sum(1 for u in files if u.endswith(s)) for s in SIDE}
print(f"{P} STAGING_URL: {base}")
print(f"{P} STAGING_ARTIFACTS: {len(arts)}")
print(f"{P} STAGING_METADATA_FILES: {sum(1 for u in targets if kind(u) == 'meta')}")
print(f"{P} STAGING_SIDECARS: " + " ".join(f"{s[1:]}={count[s]}" for s in SIDE))
if not arts:
    print(f"{P} ERROR: no artifacts under {base}")
    print(f"{P} RESULT: FAIL")
    sys.exit(1)

fail = 0
# A checksum or signature whose target is not listed.
for u in files:
    for s in SUMS + (".asc",):
        if u.endswith(s) and u[: -len(s)] not in fset:
            print(f"{P} ORPHAN_SIDECAR: {u[len(base):]}")
            fail = 1

no_strong, weak = [], []
signers, digests = {}, {}
for u in targets:
    name = u[len(base):]
    k = kind(u)
    have = [s for s in SUMS if u + s in fset]
    if k == "artifact":
        if ".sha256" not in have and ".sha512" not in have:
            no_strong.append(name)
        weak += [name + s for s in (".md5", ".sha1") if s in have]
    path = os.path.join(work, "target")
    hs = {".md5": hashlib.md5(), ".sha1": hashlib.sha1(), ".sha256": hashlib.sha256(), ".sha512": hashlib.sha512()}
    with urllib.request.urlopen(urllib.request.Request(u, headers=UA), timeout=180) as r, open(path, "wb") as fh:
        for chunk in iter(lambda: r.read(1 << 20), b""):
            fh.write(chunk)
            for h in hs.values():
                h.update(chunk)
    for s in have:
        words = get(u + s).decode("utf-8", "replace").split()
        if not words or words[0].lower() != hs[s].hexdigest():
            print(f"{P} CHECKSUM_MISMATCH: {name}{s}")
            fail = 1
    if k == "sig" or (k == "meta" and u + ".asc" not in fset):
        os.remove(path)
        continue
    if u + ".asc" not in fset:
        print(f"{P} SIG_MISSING: {name}")
        fail = 1
        os.remove(path)
        continue
    asc = os.path.join(work, "target.asc")
    with open(asc, "wb") as fh:
        fh.write(get(u + ".asc"))
    res, err = verify_sig(path, asc)
    os.remove(path); os.remove(asc)
    if err:
        print(f"{P} SIG_FAIL: {name} ({err})")
        fail = 1
        continue
    sub, primary, algo, size, halgo = res
    key_ok = algo in ("1", "2", "3") and size >= 2048
    signers[sub] = (primary, algo, size, key_ok)
    digests[halgo] = digests.get(halgo, 0) + 1
    if not key_ok:
        print(f"{P} KEY_POLICY_FAIL: {name} key {sub[-16:]} {algo_name(algo)} {size} bits")
        fail = 1
    if halgo in ("1", "2"):
        print(f"{P} DIGEST_POLICY_FAIL: {name} digest {digest_name(halgo)}")
        fail = 1

for sub, (primary, algo, size, ok) in sorted(signers.items()):
    print(f"{P} STAGING_SIGNER: {sub[-16:]} (primary {primary[-16:]}) {algo_name(algo)} {size} bits key-policy {'PASS' if ok else 'FAIL'}")
print(f"{P} STAGING_SIG_DIGESTS: " + " ".join(f"{digest_name(d)}={n}" for d, n in sorted(digests.items())))
print(f"{P} NO_SHA256_OR_SHA512: {len(no_strong)}")
for n in no_strong[:20]:
    print(f"{P}   {n}")
print(f"{P} MD5_OR_SHA1_FILES: {len(weak)}")
for n in weak[:20]:
    print(f"{P}   {n}")
if no_strong or weak:
    print(f"{P} CHECKSUM_POLICY: FINDING (release-distribution.html#sigs-and-sums: new releases must supply SHA-256 and/or SHA-512 and should not supply MD5 or SHA-1)")
else:
    print(f"{P} CHECKSUM_POLICY: PASS")
print(f"{P} RESULT: {'FAIL' if fail else 'PASS'}")
sys.exit(fail)
PY
