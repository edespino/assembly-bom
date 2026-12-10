#!/usr/bin/env bash
# ASF signing policy for the signer of all four files: the key MUST be RSA
# of at least 2048 bits (https://infra.apache.org/release-distribution.html#sigs-and-sums),
# and a SHA-1 signature digest does not meet it. Reads the signer's primary
# key from KEYS (gpg colon fields 3 and 4) and each .asc packet's digest
# algorithm. Exit 1 when any file fails the policy. Run after verify-signatures,
# in its own invocation, so a policy fail does not stop the review steps.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init key-policy
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"
SIGNING_KEY_ID="${SIGNING_KEY_ID:?Missing SIGNING_KEY_ID}"
want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
curl -fsSL -o "$work/KEYS" "$KEYS_URL"
cols=$(gpg --batch --with-colons --import-options show-only --import "$work/KEYS" 2>/dev/null)
# pub line of the key whose primary fingerprint ends in SIGNING_KEY_ID.
read -r algo bits created < <(printf '%s\n' "$cols" | awk -F: -v w="$want" '
  $1=="pub" {a=$4; b=$3; c=$6; want=1; next}
  $1=="fpr" && want { if (toupper(substr($10, length($10)-15)) == w) {print a, b, c; exit} want=0 }') || true
if [[ -z "${algo:-}" ]]; then
  log "ERROR: SIGNING_KEY_ID not found as a primary key in KEYS"
  exit 1
fi
case "$algo" in 1) aname=RSA ;; 17) aname=DSA ;; 16) aname=ElGamal ;; 22) aname=EdDSA ;; 19) aname=ECDSA ;; *) aname="algo-$algo" ;; esac
log "SIGNER_KEY: $aname $bits bits, created $(date -u -d "@$created" +%Y-%m-%d)"
fail=0
if [[ "$algo" != 1 || "$bits" -lt 2048 ]]; then
  log "KEY_POLICY: FAIL (not RSA of at least 2048 bits)"
  fail=1
else
  log "KEY_POLICY: PASS"
fi

files=("$ARTIFACT_PATH/$SRC_ARCHIVE" "$ARTIFACT_PATH/$BIN_ARCHIVE")
for i in "${!PIP_SUBDIRS[@]}"; do files+=("$PIP_PATH/${PIP_SUBDIRS[$i]}/${PIP_FILES[$i]}"); done
for file in "${files[@]}"; do
  pk=$(gpg --batch --list-packets "$file.asc" 2>/dev/null || true)
  d=$(awk '/digest algo/ {for (i=1;i<=NF;i++) if ($i=="algo") {print $(i+1)+0; exit}}' <<< "$pk")
  s=$(awk '/signature packet: algo/ {gsub(",","",$4); print $4; exit}' <<< "$pk")
  case "$d" in 2) dn=SHA-1 ;; 8) dn=SHA-256 ;; 9) dn=SHA-384 ;; 10) dn=SHA-512 ;; 11) dn=SHA-224 ;; *) dn="digest-$d" ;; esac
  log "SIG_PACKET: $(basename "$file") pubkey-algo $s digest $dn"
  if [[ "$d" == 2 || -z "$d" ]]; then
    log "DIGEST_POLICY: FAIL $(basename "$file")"
    fail=1
  fi
done
if [[ "$fail" -ne 0 ]]; then log "RESULT: FAIL"; exit 1; fi
log "RESULT: PASS"
