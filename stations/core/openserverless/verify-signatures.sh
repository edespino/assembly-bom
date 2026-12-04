#!/usr/bin/env bash
# Re-run gpg --verify. Require one VALIDSIG from the key the vote names.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-verify-signatures] ERROR: this step is openserverless-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
SIGNING_KEY_ID="${SIGNING_KEY_ID:?Missing SIGNING_KEY_ID}"
want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')
if [[ ! "$want" =~ ^[0-9A-F]{8}$ && ! "$want" =~ ^[0-9A-F]{16}$ ]]; then
  echo "[openserverless-verify-signatures] ERROR: SIGNING_KEY_ID must be 8 or 16 hex characters"
  exit 1
fi

digest_of() {
  local file=$1 raw
  raw=$(tr -d '\r' < "$file")
  if [[ "$raw" == *:* ]]; then
    raw=${raw##*:}
  else
    raw=$(awk 'NF { print $1; exit }' "$file")
  fi
  printf '%s' "$raw" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]'
}

verify_one() {
  local file=$1 sig=$2 sha=$3 label=$4
  local expected actual status parsed parse_rc suffix
  echo "[openserverless-verify-signatures] Verifying $label"
  if [[ ! -f "$file" || ! -f "$sig" || ! -f "$sha" ]]; then
    echo "[openserverless-verify-signatures] ERROR: missing artifact, .asc, or .sha512 for $label"
    return 1
  fi
  expected=$(digest_of "$sha")
  actual=$(sha512sum "$file" | awk '{print $1}' | tr '[:upper:]' '[:lower:]')
  if [[ -z "$expected" || "$expected" != "$actual" ]]; then
    echo "[openserverless-verify-signatures] ERROR: SHA-512 mismatch for $label"
    return 1
  fi
  echo "[openserverless-verify-signatures] SHA-512 matched: $label"
  status=$(gpg --status-fd 1 --verify "$sig" "$file" 2>/dev/null || true)
  set +e
  parsed=$(printf '%s\n' "$status" | awk -v nlen="${#want}" '
    $1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") { bad=1 }
    $1=="[GNUPG:]" && $2=="VALIDSIG" { n++; fpr=$12; nf=NF }
    END {
      if (bad) exit 3
      if (n!=1) exit 2
      if (nf < 12) exit 4
      if (fpr !~ /^[0-9A-Fa-f]{40}$/) exit 5
      print substr(fpr, length(fpr)-nlen+1)
    }
  ')
  parse_rc=$?
  set -e
  suffix=$(printf '%s' "$parsed" | tr '[:lower:]' '[:upper:]')
  if [[ "$parse_rc" -ne 0 || "$suffix" != "$want" ]]; then
    echo "[openserverless-verify-signatures] ERROR: VALIDSIG primary suffix does not match the vote"
    return 1
  fi
  echo "[openserverless-verify-signatures] VALIDSIG matched the vote key id: $label"
}

mapfile -t artifacts < <(cat "$ARTIFACT_PATH/.discovered-src-artifacts" "$ARTIFACT_PATH/.discovered-bin-artifacts" 2>/dev/null | sed '/^$/d')
if [[ ${#artifacts[@]} -eq 0 ]]; then
  echo "[openserverless-verify-signatures] ERROR: no discovered artifacts"
  exit 1
fi

fail=0
for artifact in "${artifacts[@]}"; do
  verify_one "$ARTIFACT_PATH/$artifact" "$ARTIFACT_PATH/${artifact}.asc" "$ARTIFACT_PATH/${artifact}.sha512" "$artifact" || fail=1
done

if [[ "$fail" -ne 0 ]]; then
  echo "[openserverless-verify-signatures] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-verify-signatures] RESULT: PASS"
exit 0
