#!/usr/bin/env bash
# Fail if the key policy passes a DSA (1024 or 2048 bits), short RSA or
# EdDSA key, a SHA-1 or MD5 signature digest, a bad signature, a missing data file or a wrong signer,
# or fails a 3072-bit RSA key with a SHA-512 digest.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
station="$here/apache-key-policy.sh"
work=$(mktemp -d)
trap 'gpgconf --homedir "$work/gen" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

gen="$work/gen"; mkdir -m 700 "$gen"
g() { gpg --homedir "$gen" --batch --pinentry-mode loopback --passphrase '' "$@"; }
for a in rsa3072 rsa1024 dsa1024 dsa2048 ed25519; do
  g --quick-gen-key "t-$a" "$a" sign never >/dev/null 2>&1 || fail "cannot generate $a"
done
g --armor --export > "$work/KEYS"
fpr() { gpg --homedir "$gen" --with-colons --list-keys "t-$1" | awk -F: '$1=="fpr" {print $10; exit}'; }
good=$(fpr rsa3072)

# make <case> <key> <digest>: one artifact dir with one signed file.
make_case() {
  local d="$work/parts/$1/p-artifacts"; mkdir -p "$d"
  echo "payload $1" > "$d/p-1.0-src.tar.gz"
  g --yes -u "t-$2" --digest-algo "$3" --armor --detach-sign -o "$d/p-1.0-src.tar.gz.asc" "$d/p-1.0-src.tar.gz" 2>/dev/null
}
run() {
  NAME=p KEYS_URL="file://$work/KEYS" PARTS_DIR="$work/parts/$1" SIGNING_KEY_ID="${2:-}" \
    bash "$station" > "$work/log-$1" 2>&1
}
expect_pass() { run "$@" || { cat "$work/log-$1"; fail "$1 should pass"; }; }
expect_fail() { if run "$@"; then cat "$work/log-$1"; fail "$1 should fail"; fi; }

make_case ok rsa3072 SHA512
expect_pass ok "${good: -16}"
grep -q 'RSA 3072 bits.*digest SHA-512 key-policy PASS digest-policy PASS' "$work/log-ok" || fail "ok line"
expect_pass ok "${good: -8}"

make_case rsa1024 rsa1024 SHA512; expect_fail rsa1024
grep -q 'RSA 1024 bits.*key-policy FAIL' "$work/log-rsa1024" || fail "rsa1024 line"
make_case dsa dsa1024 SHA256; expect_fail dsa
grep -q 'DSA 1024 bits.*key-policy FAIL' "$work/log-dsa" || fail "dsa line"
make_case ed ed25519 SHA512; expect_fail ed
grep -q 'EdDSA.*key-policy FAIL' "$work/log-ed" || fail "ed line"
make_case dsa2048 dsa2048 SHA256; expect_fail dsa2048
grep -q 'DSA 2048 bits.*key-policy FAIL' "$work/log-dsa2048" || fail "dsa2048 line"
if make_case md5 rsa3072 MD5; then
  # GnuPG either reports the MD5 digest (policy fail) or refuses it (ERRSIG).
  expect_fail md5
  grep -q 'digest MD5 .*digest-policy FAIL\|SIG_FAIL: .*(ERRSIG)' "$work/log-md5" || { cat "$work/log-md5"; fail "md5 line"; }
else
  echo "apache-key-policy-test: MD5 signature fixture not supported by this GnuPG; case skipped"
fi
make_case sha1 rsa3072 SHA1; expect_fail sha1
grep -q 'digest SHA-1 key-policy PASS digest-policy FAIL' "$work/log-sha1" || fail "sha1 line"

make_case bad rsa3072 SHA512
echo tampered >> "$work/parts/bad/p-artifacts/p-1.0-src.tar.gz"
expect_fail bad; grep -q "SIG_FAIL: .*BADSIG" "$work/log-bad" || fail "badsig line"

make_case nodata rsa3072 SHA512
rm "$work/parts/nodata/p-artifacts/p-1.0-src.tar.gz"
expect_fail nodata; grep -q 'has no data file' "$work/log-nodata" || fail "nodata line"

make_case signer rsa3072 SHA512
expect_fail signer 0123456789ABCDEF; grep -q SIGNER_MISMATCH "$work/log-signer" || fail "signer line"
expect_fail signer 12345; grep -q 'must be 8 or 16 hex' "$work/log-signer" || fail "key id length"

# A second artifact dir (NAME-*-artifacts) is read too.
make_case two rsa3072 SHA512
mkdir -p "$work/parts/two/p-pip-artifacts"
echo pip > "$work/parts/two/p-pip-artifacts/p-1.0.tar.gz"
g --yes -u t-dsa1024 --armor --detach-sign -o "$work/parts/two/p-pip-artifacts/p-1.0.tar.gz.asc" "$work/parts/two/p-pip-artifacts/p-1.0.tar.gz" 2>/dev/null
expect_fail two; grep -q 'p-pip-artifacts/p-1.0.tar.gz.asc .*DSA' "$work/log-two" || fail "second dir not read"

mkdir -p "$work/parts/empty/p-artifacts"; expect_fail empty
grep -q 'no .asc files' "$work/log-empty" || fail "empty line"

echo "apache-key-policy-test: PASS"
