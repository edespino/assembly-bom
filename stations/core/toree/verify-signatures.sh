#!/usr/bin/env bash
# Signer check for all four signed files: src and bin (discover, from
# RELEASE_URL) and the two pip sdists (review-release-set). For each file:
# sha512sum -c run the way a downloader runs it, then gpg --status-fd with a
# fresh keyring from KEYS_URL. Requires exactly one VALIDSIG whose primary
# fingerprint is a primary key in KEYS and ends in SIGNING_KEY_ID. Prints
# only the 16-character tail. Key algorithm and digest policy is stations/generic/apache-key-policy.sh.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init verify-signatures
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"
SIGNING_KEY_ID="${SIGNING_KEY_ID:?Missing SIGNING_KEY_ID}"
want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')
if [[ ! "$want" =~ ^[0-9A-F]{16}$ ]]; then
  log "ERROR: SIGNING_KEY_ID is not 16 hex"
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
curl -fsSL -o "$work/KEYS" "$KEYS_URL"
if ! keys_colons=$(gpg --batch --with-colons --import-options show-only --import "$work/KEYS" 2>/dev/null); then
  log "ERROR: cannot read KEYS"
  exit 1
fi
mapfile -t key_fprs < <(printf '%s\n' "$keys_colons" | awk -F: '
  $1=="pub" {want=1; next}
  $1=="fpr" && want {print toupper($10); want=0}
')
log "KEYS primary keys: ${#key_fprs[@]}"
gpg --batch --import "$work/KEYS" >/dev/null 2>&1 || { log "ERROR: KEYS import failed"; exit 1; }

files=("$ARTIFACT_PATH/$SRC_ARCHIVE" "$ARTIFACT_PATH/$BIN_ARCHIVE")
for i in "${!PIP_SUBDIRS[@]}"; do files+=("$PIP_PATH/${PIP_SUBDIRS[$i]}/${PIP_FILES[$i]}"); done

fail=0
for file in "${files[@]}"; do
  artifact=$(basename "$file") dir=$(dirname "$file")
  log "Verifying $artifact"
  if [[ ! -f "$file" || ! -f "$file.asc" || ! -f "$file.sha512" ]]; then
    log "ERROR: missing artifact, .asc, or .sha512 for $artifact"
    fail=1; continue
  fi
  if grep -q $'\r' "$file.sha512"; then log "SHA512_CRLF: $artifact"; fi
  # Bind the published digest to this file: hash the download itself and
  # require the name in the checksum file, when it names one, to match.
  read -r want_sum want_name _ < <(tr -d '\r' < "$file.sha512" | head -n 1) || true
  want_name=${want_name#\*}
  if [[ -n "${want_name:-}" && "$want_name" != "$artifact" ]]; then
    log "ERROR: $artifact.sha512 names $want_name"
    fail=1; continue
  fi
  have_sum=$(sha512sum "$file" | awk '{print $1}')
  if [[ ! "${want_sum:-}" =~ ^[0-9a-fA-F]{128}$ || "${want_sum,,}" != "$have_sum" ]]; then
    log "ERROR: SHA-512 of $artifact does not match $artifact.sha512"
    fail=1; continue
  fi
  log "SHA512_OK: $artifact"
  set +e
  status=$(gpg --batch --status-fd 1 --verify "$file.asc" "$file" 2>/dev/null)
  verify_rc=$?
  fpr=$(printf '%s\n' "$status" | awk '
    $1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") { bad=1 }
    $1=="[GNUPG:]" && $2=="VALIDSIG" { n++; f=$12; nf=NF }
    END {
      if (bad) exit 3
      if (n!=1) exit 2
      if (nf < 12) exit 4
      if (f !~ /^[0-9A-Fa-f]{40}$/) exit 5
      print toupper(f)
    }')
  parse_rc=$?
  set -e
  if [[ "$verify_rc" -ne 0 || "$parse_rc" -ne 0 || -z "$fpr" ]]; then
    log "ERROR: no single clean VALIDSIG for $artifact (gpg $verify_rc, parse $parse_rc)"
    fail=1; continue
  fi
  log "KEY_SUFFIX: ${fpr: -16}"
  in_keys=0
  for k in "${key_fprs[@]}"; do [[ "$k" == "$fpr" ]] && in_keys=1; done
  if [[ "$in_keys" -ne 1 ]]; then
    log "ERROR: signing key is not a primary key in KEYS"
    fail=1; continue
  fi
  if [[ "${fpr: -16}" != "$want" ]]; then
    log "ERROR: signer tail is not SIGNING_KEY_ID"
    fail=1; continue
  fi
  log "GPG_GOOD: $artifact signed by SIGNING_KEY_ID, a primary key in KEYS"
done
if [[ "$fail" -ne 0 ]]; then log "RESULT: FAIL"; exit 1; fi
log "RESULT: PASS"
