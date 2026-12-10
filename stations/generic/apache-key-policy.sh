#!/usr/bin/env bash
# ASF signing policy for every signature in the release set.
#
# https://infra.apache.org/release-distribution.html#sigs-and-sums:
# "Signing keys for new artifacts must be RSA and at least 2048 bit" and
# "Signatures should be cryptographically strong". A SHA-1 or MD5 signature
# digest is not strong. For each .asc under the artifact directories, with a
# fresh keyring holding only KEYS, this reads the gpg status line VALIDSIG
# (field 3 the signing key, 9 its algorithm, 10 the digest, 12 the primary
# key), then the signing key's size and algorithm from the keyring.
#
# Exit 1 when a signature does not verify, a data file is missing, or a key
# or digest fails the policy. Run it after the signature step, in its own
# invocation when the review must go on past a policy fail.
#
# Env: NAME, KEYS_URL, PARTS_DIR (default ~/bom-parts). KEY_POLICY_DIRS,
# newline separated, overrides the default $PARTS_DIR/$NAME-artifacts plus
# $PARTS_DIR/$NAME-*-artifacts. SIGNING_KEY_ID (8 or 16 hex), when set, must
# be the tail of the primary fingerprint on every signature.
set -euo pipefail
IFS=$'\n\t'

NAME="${NAME:?Missing NAME environment variable}"
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
log() { echo "[key-policy] $*"; }

dirs=()
if [[ -n "${KEY_POLICY_DIRS:-}" ]]; then
  while IFS= read -r d; do [[ -n "$d" ]] && dirs+=("$d"); done <<< "$KEY_POLICY_DIRS"
else
  for d in "$PARTS_DIR/$NAME-artifacts" "$PARTS_DIR/$NAME"-*-artifacts; do
    [[ -d "$d" ]] && dirs+=("$d")
  done
fi
if [[ ${#dirs[@]} -eq 0 ]]; then
  log "ERROR: no artifact directory for $NAME under $PARTS_DIR"
  exit 1
fi

want=""
if [[ -n "${SIGNING_KEY_ID:-}" ]]; then
  want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')
  if [[ ! "$want" =~ ^([0-9A-F]{8}|[0-9A-F]{16})$ ]]; then
    log "ERROR: SIGNING_KEY_ID must be 8 or 16 hex characters"
    exit 1
  fi
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
case "$KEYS_URL" in
  file://*) cp "${KEYS_URL#file://}" "$work/KEYS" ;;
  *) curl -fsSL -o "$work/KEYS" "$KEYS_URL" ;;
esac
gpg --batch --import "$work/KEYS" >/dev/null 2>&1 || true

algo_name() {
  case "$1" in 1|2|3) echo RSA ;; 16|20) echo ElGamal ;; 17) echo DSA ;; 18) echo ECDH ;; 19) echo ECDSA ;; 22) echo EdDSA ;; *) echo "algo-$1" ;; esac
}
digest_name() {
  case "$1" in 1) echo MD5 ;; 2) echo SHA-1 ;; 3) echo RIPEMD-160 ;; 8) echo SHA-256 ;; 9) echo SHA-384 ;; 10) echo SHA-512 ;; 11) echo SHA-224 ;; *) echo "digest-$1" ;; esac
}

sigs=()
for d in "${dirs[@]}"; do
  if ! find "$d" -type f -name '*.asc' -print0 > "$work/list" || ! sort -z "$work/list" > "$work/list.sorted"; then
    log "ERROR: cannot walk $d"
    exit 1
  fi
  while IFS= read -r -d '' f; do sigs+=("$f"); done < "$work/list.sorted"
done
if [[ ${#sigs[@]} -eq 0 ]]; then
  log "ERROR: no .asc files under: $(IFS=" "; echo "${dirs[*]}")"
  exit 1
fi

fail=0
keys_seen=" "
for asc in "${sigs[@]}"; do
  data="${asc%.asc}"
  rel="${asc#"$PARTS_DIR"/}"
  if [[ ! -f "$data" ]]; then
    log "SIG_FAIL: $rel has no data file"
    fail=1; continue
  fi
  if st=$(gpg --batch --status-fd 1 --verify "$asc" "$data" 2>/dev/null); then grc=0; else grc=$?; fi
  if awk '$1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") {f=1} END {exit !f}' <<< "$st"; then
    log "SIG_FAIL: $rel ($(awk '$1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") {print $2; exit}' <<< "$st"))"
    fail=1; continue
  fi
  if [[ "$grc" -ne 0 ]]; then
    log "SIG_FAIL: $rel (gpg exit $grc)"
    fail=1; continue
  fi
  vs=$(awk '$1=="[GNUPG:]" && $2=="VALIDSIG"' <<< "$st")
  n=$(grep -c . <<< "$vs" || true)
  if [[ "$n" -ne 1 ]]; then
    log "SIG_FAIL: $rel (VALIDSIG lines: $n)"
    fail=1; continue
  fi
  IFS=' ' read -r subfpr palgo halgo primary < <(awk '{print $3, $9, $10, $12}' <<< "$vs")
  if [[ ! "${primary:-}" =~ ^[0-9A-F]{40}$ ]]; then
    log "SIG_FAIL: $rel (no primary fingerprint in VALIDSIG)"
    fail=1; continue
  fi
  # Size and algorithm of the key that made the signature (primary or subkey).
  cols=$(gpg --batch --with-colons --fixed-list-mode --list-keys "$primary" 2>/dev/null || true)
  IFS=' ' read -r ksize kalgo kcreated < <(awk -F: -v s="$subfpr" '
    $1=="pub" || $1=="sub" {sz=$3; al=$4; cr=$6; next}
    $1=="fpr" && $10==s {print sz, al, cr; exit}' <<< "$cols") || true
  [[ "${ksize:-}" =~ ^[0-9]+$ ]] || ksize=""
  if [[ -z "${ksize:-}" ]]; then
    log "SIG_FAIL: $rel (signing key not in KEYS)"
    fail=1; continue
  fi
  created=$(date -u -d "@$kcreated" +%Y-%m-%d 2>/dev/null || date -u -r "$kcreated" +%Y-%m-%d)
  tail16=${primary: -16}
  kp=PASS
  if [[ "$kalgo" != 1 && "$kalgo" != 2 && "$kalgo" != 3 ]] || [[ "$ksize" -lt 2048 ]]; then kp=FAIL; fi
  dp=PASS
  if [[ "$halgo" == 1 || "$halgo" == 2 ]]; then dp=FAIL; fi
  log "SIG: $rel key $tail16 $(algo_name "$kalgo") $ksize bits created $created digest $(digest_name "$halgo") key-policy $kp digest-policy $dp"
  [[ "$kp" == FAIL || "$dp" == FAIL ]] && fail=1
  if [[ -n "$want" && "${primary: -${#want}}" != "$want" ]]; then
    log "SIGNER_MISMATCH: $rel signed by $tail16, SIGNING_KEY_ID $want"
    fail=1
  fi
  case "$keys_seen" in *" $tail16 "*) ;; *) keys_seen+="$tail16 " ;; esac
done

log "SIGNATURES: ${#sigs[@]}"
log "SIGNER_KEYS:${keys_seen% }"
if [[ "$fail" -ne 0 ]]; then
  log "RESULT: FAIL"
  exit 1
fi
log "RESULT: PASS"
