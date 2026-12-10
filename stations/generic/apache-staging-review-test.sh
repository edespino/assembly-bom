#!/usr/bin/env bash
# Fail if the staging review passes a wrong checksum (also on an .asc), an
# orphan sidecar, a missing or bad signature, a release file that only
# starts like maven-metadata, a weak signing subkey in either order, a
# non-RSA key of 2048 bits, a SHA-1 or MD5 signature digest; hides MD5 and
# SHA-1 only checksums; flags a clean repository with an unsigned catalog;
# or fails when STAGING_URL is unset.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
station="$here/apache-staging-review.sh"
work=$(mktemp -d)
srv_pid=""
trap '[[ -n "$srv_pid" ]] && kill "$srv_pid" 2>/dev/null; gpgconf --homedir "$work/gen" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

gen="$work/gen"; mkdir -m 700 "$gen"
g() { gpg --homedir "$gen" --batch --pinentry-mode loopback --passphrase '' "$@"; }
g --quick-gen-key t-rsa rsa3072 sign never >/dev/null 2>&1
g --quick-gen-key t-dsa2048 dsa2048 sign never >/dev/null 2>&1
g --quick-gen-key t-mixed rsa3072 sign never >/dev/null 2>&1
mixed=$(g --with-colons -k t-mixed | awk -F: '$1=="fpr" {print $10; exit}')
g --quick-add-key "$mixed" rsa1024 sign never >/dev/null 2>&1
weak_sub=$(g --with-colons -k t-mixed | awk -F: '$1=="sub" {s=1; next} s && $1=="fpr" {print $10; exit}')
[[ -n "$weak_sub" ]] || fail "no weak subkey fixture"
g --armor --export > "$work/KEYS"

root="$work/www"
sum() { case $1 in md5) md5sum "$2" ;; sha1) sha1sum "$2" ;; sha512) sha512sum "$2" ;; esac | cut -d' ' -f1 > "$2.$1"; }
sign() { g --yes -u "$1" ${3:+--digest-algo "$3"} --armor --detach-sign -o "$2.asc" "$2" 2>/dev/null; }
# add <repo> <key> <sidecar...>: one jar and pom, signed, with those checksums;
# maven-metadata.xml with the same checksums and no signature.
add() {
  local repo=$1 key=$2; shift 2
  local d="$root/$repo/org/apache/p/p-core/1.0"; mkdir -p "$d"
  echo "jar $repo" > "$d/p-core-1.0.jar"; echo "<project/>" > "$d/p-core-1.0.pom"
  echo "<metadata/>" > "$root/$repo/org/apache/p/p-core/maven-metadata.xml"
  for f in "$d/p-core-1.0.jar" "$d/p-core-1.0.pom" "$root/$repo/org/apache/p/p-core/maven-metadata.xml"; do
    for s in "$@"; do sum "$s" "$f"; done
    [[ "$f" == *maven-metadata.xml ]] || sign "t-$key" "$f"
  done
}
J=org/apache/p/p-core/1.0/p-core-1.0.jar
add good rsa sha512; echo "<archetype-catalog/>" > "$root/good/archetype-catalog.xml"
echo "<metadata/>" > "$root/good/org/apache/p/p-core/maven-metadata-central.xml"
echo "<metadata/>" > "$root/good/org/apache/p/p-core/maven-metadata-release-staging.xml"
add nexus rsa md5 sha1
add mismatch rsa sha512; echo "jar other" | sha512sum | cut -d' ' -f1 > "$root/mismatch/$J.sha512"
add ascsum rsa sha512; echo 0123456789abcdef0123456789abcdef > "$root/ascsum/$J.asc.md5"
add orphan rsa sha512; echo 00 > "$root/orphan/org/apache/p/p-core/1.0/gone-1.0.jar.sha512"
add noasc rsa sha512; rm "$root/noasc/org/apache/p/p-core/1.0/p-core-1.0.pom.asc"
add prefix rsa sha512; echo tool > "$root/prefix/org/apache/p/p-core/1.0/maven-metadata-tool-1.0.jar"
add badsig rsa sha512; echo x >> "$root/badsig/$J"; sum sha512 "$root/badsig/$J"
add dsa2048 dsa2048 sha512
add sha1sig rsa sha512; sign t-rsa "$root/sha1sig/$J" SHA1
md5_fixture=1
add md5sig rsa sha512; sign t-rsa "$root/md5sig/$J" MD5 || md5_fixture=0
# One file signed by the primary (RSA 3072), one by its weak subkey, both
# forced, in both orders of the sorted walk (jar before pom).
P=org/apache/p/p-core/1.0/p-core-1.0.pom
add weakfirst mixed sha512; sign "$weak_sub!" "$root/weakfirst/$J"; sign "$mixed!" "$root/weakfirst/$P"
add weaklast mixed sha512; sign "$mixed!" "$root/weaklast/$J"; sign "$weak_sub!" "$root/weaklast/$P"
mkdir -p "$root/empty/org"

port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$root" >/dev/null 2>&1 &
srv_pid=$!
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$port/" >/dev/null && break; sleep 0.1; done

run() { NAME=p KEYS_URL="file://$work/KEYS" STAGING_URL="${2-http://127.0.0.1:$port/$1/}" bash "$station" > "$work/log-$1" 2>&1; }
expect_pass() { run "$@" || { cat "$work/log-$1"; fail "$1 should pass"; }; }
expect_fail() { if run "$@"; then cat "$work/log-$1"; fail "$1 should fail"; fi; }
has() { grep -q -- "$2" "$work/log-$1" || { cat "$work/log-$1"; fail "$1: missing $2"; }; }

expect_pass good
has good 'CHECKSUM_POLICY: PASS'; has good 'STAGING_ARTIFACTS: 2'; has good 'STAGING_METADATA_FILES: 4'
has good 'RSA 3072 bits key-policy PASS'
expect_pass nexus
has nexus 'CHECKSUM_POLICY: FINDING'; has nexus 'NO_SHA256_OR_SHA512: 2'; has nexus 'MD5_OR_SHA1_FILES: 4'

expect_fail mismatch; has mismatch "CHECKSUM_MISMATCH: $J.sha512"
expect_fail ascsum; has ascsum "CHECKSUM_MISMATCH: $J.asc.md5"
expect_fail orphan; has orphan 'ORPHAN_SIDECAR: org/apache/p/p-core/1.0/gone-1.0.jar.sha512'
expect_fail noasc; has noasc 'SIG_MISSING: org/apache/p/p-core/1.0/p-core-1.0.pom'
expect_fail prefix; has prefix 'SIG_MISSING: org/apache/p/p-core/1.0/maven-metadata-tool-1.0.jar'
expect_fail badsig; has badsig 'SIG_FAIL: .*BADSIG'
expect_fail dsa2048; has dsa2048 'KEY_POLICY_FAIL: .* DSA 2048 bits'
expect_fail sha1sig; has sha1sig "DIGEST_POLICY_FAIL: $J digest SHA-1"
grep -q 'KEY_POLICY_FAIL' "$work/log-sha1sig" && fail "sha1sig: key flagged"
if [[ "$md5_fixture" -eq 1 ]]; then
  # GnuPG either reports the MD5 digest (the station's policy fails it) or
  # refuses the signature itself (ERRSIG); both must fail this artifact.
  expect_fail md5sig
  grep -q "DIGEST_POLICY_FAIL: $J digest MD5\|SIG_FAIL: $J (ERRSIG)" "$work/log-md5sig" || { cat "$work/log-md5sig"; fail "md5sig: not failed on MD5"; }
else
  echo "apache-staging-review-test: MD5 signature fixture not supported by this GnuPG; case skipped"
fi
for c in weakfirst weaklast; do
  expect_fail $c
  has $c "STAGING_SIGNER: ${mixed: -16} (primary ${mixed: -16}) RSA 3072 bits key-policy PASS"
  has $c "STAGING_SIGNER: ${weak_sub: -16} (primary ${mixed: -16}) RSA 1024 bits key-policy FAIL"
done
has weakfirst "KEY_POLICY_FAIL: $J key ${weak_sub: -16} RSA 1024 bits"
has weaklast "KEY_POLICY_FAIL: $P key ${weak_sub: -16} RSA 1024 bits"
expect_fail empty; has empty 'no artifacts'
expect_pass unset ""; has unset 'STAGING: none'

echo "apache-staging-review-test: PASS"
