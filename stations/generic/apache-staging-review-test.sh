#!/usr/bin/env bash
# Fail if the staging review passes a bad checksum, a missing or bad
# signature or a DSA signer, hides MD5 and SHA-1 only checksums, flags a
# repository with SHA-512 files, or fails when STAGING_URL is unset.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
station="$here/apache-staging-review.sh"
work=$(mktemp -d)
srv_pid=""
trap '[[ -n "$srv_pid" ]] && kill "$srv_pid" 2>/dev/null; gpgconf --homedir "$work/gen" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

gen="$work/gen"; mkdir -m 700 "$gen"
g() { gpg --homedir "$gen" --batch --pinentry-mode loopback --passphrase '' "$@"; }
g --quick-gen-key "t-rsa" rsa3072 sign never >/dev/null 2>&1
g --quick-gen-key "t-dsa" dsa1024 sign never >/dev/null 2>&1
g --armor --export > "$work/KEYS"

root="$work/www"
# add <repo> <key> <sidecar...>: one jar and pom with the given checksum sidecars.
add() {
  local repo=$1 key=$2; shift 2
  local d="$root/$repo/org/apache/p/p-core/1.0"; mkdir -p "$d"
  echo "jar $repo" > "$d/p-core-1.0.jar"; echo "<project/>" > "$d/p-core-1.0.pom"
  echo "<metadata/>" > "$root/$repo/org/apache/p/p-core/maven-metadata.xml"
  for f in "$d/p-core-1.0.jar" "$d/p-core-1.0.pom" "$root/$repo/org/apache/p/p-core/maven-metadata.xml"; do
    for s in "$@"; do
      case $s in
        md5) md5sum "$f" | cut -d' ' -f1 > "$f.md5" ;;
        sha1) sha1sum "$f" | cut -d' ' -f1 > "$f.sha1" ;;
        sha512) sha512sum "$f" | cut -d' ' -f1 > "$f.sha512" ;;
      esac
    done
    [[ "$f" == *maven-metadata.xml ]] || g --yes -u "t-$key" --armor --detach-sign -o "$f.asc" "$f" 2>/dev/null
  done
}
add good rsa sha512
echo "<archetype-catalog/>" > "$root/good/archetype-catalog.xml"
add nexus rsa md5 sha1
add mismatch rsa sha512; echo 0000 > "$root/mismatch/org/apache/p/p-core/1.0/p-core-1.0.jar.sha512"
add noasc rsa sha512; rm "$root/noasc/org/apache/p/p-core/1.0/p-core-1.0.pom.asc"
add badsig rsa sha512; echo x >> "$root/badsig/org/apache/p/p-core/1.0/p-core-1.0.jar"
sha512sum "$root/badsig/org/apache/p/p-core/1.0/p-core-1.0.jar" | cut -d' ' -f1 > "$root/badsig/org/apache/p/p-core/1.0/p-core-1.0.jar.sha512"
add dsa dsa sha512
mkdir -p "$root/empty/org"

port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$root" >/dev/null 2>&1 &
srv_pid=$!
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$port/" >/dev/null && break; sleep 0.1; done

run() { NAME=p KEYS_URL="file://$work/KEYS" STAGING_URL="${2-http://127.0.0.1:$port/$1/}" bash "$station" > "$work/log-$1" 2>&1; }
expect_pass() { run "$@" || { cat "$work/log-$1"; fail "$1 should pass"; }; }
expect_fail() { if run "$@"; then cat "$work/log-$1"; fail "$1 should fail"; fi; }

expect_pass good
grep -q 'NO_SHA256_OR_SHA512: 1' "$work/log-good" || fail "unsigned catalog without checksum not listed"
grep -q 'STAGING_ARTIFACTS: 2' "$work/log-good" || fail "good artifact count"
grep -q 'STAGING_METADATA_FILES: 2' "$work/log-good" || fail "good metadata count"
grep -q 'STAGING_SIGNER: .* RSA 3072 bits key-policy PASS' "$work/log-good" || fail "good signer"

expect_pass nexus
grep -q 'CHECKSUM_POLICY: FINDING' "$work/log-nexus" || fail "nexus finding"
grep -q 'NO_SHA256_OR_SHA512: 3' "$work/log-nexus" || fail "nexus no-strong count"
grep -q 'MD5_OR_SHA1_FILES: 6' "$work/log-nexus" || fail "nexus weak count"

expect_fail mismatch; grep -q 'CHECKSUM_MISMATCH: org/apache/p/p-core/1.0/p-core-1.0.jar.sha512' "$work/log-mismatch" || fail "mismatch line"
expect_fail noasc; grep -q 'SIG_MISSING: org/apache/p/p-core/1.0/p-core-1.0.pom' "$work/log-noasc" || fail "noasc line"
expect_fail badsig; grep -q 'SIG_FAIL: .*BADSIG' "$work/log-badsig" || fail "badsig line"
expect_fail dsa; grep -q 'DSA 1024 bits key-policy FAIL' "$work/log-dsa" || fail "dsa line"
expect_fail empty; grep -q 'no artifacts' "$work/log-empty" || fail "empty line"
expect_pass unset ""; grep -q 'STAGING: none' "$work/log-unset" || fail "unset line"

echo "apache-staging-review-test: PASS"
