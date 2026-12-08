#!/usr/bin/env bash
# Re-run gpg --verify with status output. The vote call names no signing key,
# so require exactly one VALIDSIG whose primary fingerprint is one of the
# fingerprints in KEYS_URL. Print the signer uid and the 16-character tail,
# not the fingerprint.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-verify-signatures] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"

echo "[maka-verify-signatures] Component: $NAME"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL -o "$work/KEYS" "$KEYS_URL"
if ! keys_colons=$(gpg --batch --with-colons --import-options show-only --import "$work/KEYS" 2>/dev/null); then
  echo "[maka-verify-signatures] ERROR: cannot read KEYS"
  exit 1
fi
# Primary fingerprints only: the fpr record that follows each pub record.
mapfile -t key_fprs < <(printf '%s\n' "$keys_colons" | awk -F: '
  $1=="pub" {want=1; next}
  $1=="fpr" && want {print toupper($10); want=0}
')
if [[ ${#key_fprs[@]} -eq 0 ]]; then
  echo "[maka-verify-signatures] ERROR: no primary fingerprints in KEYS"
  exit 1
fi
echo "[maka-verify-signatures] KEYS primary keys: ${#key_fprs[@]}"
gpg --batch --import "$work/KEYS" >/dev/null 2>&1 || true

mapfile -t artifacts < <(cat "$ARTIFACT_PATH/.discovered-src-artifacts" "$ARTIFACT_PATH/.discovered-bin-artifacts" | sed '/^$/d')
if [[ ${#artifacts[@]} -eq 0 ]]; then
  echo "[maka-verify-signatures] ERROR: no discovered artifacts"
  exit 1
fi

fail=0
for artifact in "${artifacts[@]}"; do
  sig="$ARTIFACT_PATH/${artifact}.asc"
  file="$ARTIFACT_PATH/$artifact"
  sha="$ARTIFACT_PATH/${artifact}.sha512"
  echo "[maka-verify-signatures] Verifying $artifact"
  if [[ ! -f "$file" || ! -f "$sig" || ! -f "$sha" ]]; then
    echo "[maka-verify-signatures] ERROR: missing artifact, .asc, or .sha512 for $artifact"
    fail=1
    continue
  fi
  expected=$(awk '{print $1}' "$sha")
  actual=$(sha512sum "$file" | awk '{print $1}')
  if [[ "$expected" != "$actual" ]]; then
    echo "[maka-verify-signatures] ERROR: SHA-512 mismatch for $artifact"
    fail=1
    continue
  fi
  echo "[maka-verify-signatures] SHA512_OK: $artifact"
  status=$(gpg --batch --status-fd 1 --verify "$sig" "$file" 2>/dev/null || true)
  set +e
  fpr=$(printf '%s\n' "$status" | awk '
    $1=="[GNUPG:]" && ($2=="BADSIG" || $2=="ERRSIG" || $2=="EXPKEYSIG" || $2=="REVKEYSIG" || $2=="EXPSIG") { bad=1 }
    $1=="[GNUPG:]" && $2=="VALIDSIG" { n++; f=$12; nf=NF }
    END {
      if (bad) exit 3
      if (n!=1) exit 2
      if (nf < 12) exit 4
      if (f !~ /^[0-9A-Fa-f]{40}$/) exit 5
      print toupper(f)
    }
  ')
  parse_rc=$?
  set -e
  if [[ "$parse_rc" -ne 0 || -z "$fpr" ]]; then
    echo "[maka-verify-signatures] ERROR: no single clean VALIDSIG for $artifact (parse rc ${parse_rc})"
    fail=1
    continue
  fi
  in_keys=0
  for k in "${key_fprs[@]}"; do
    [[ "$k" == "$fpr" ]] && in_keys=1
  done
  uid=$(gpg --batch --with-colons --list-keys "$fpr" 2>/dev/null | awk -F: '$1=="uid" {print $10; exit}')
  echo "[maka-verify-signatures] KEY_SUFFIX: ${fpr: -16}"
  echo "[maka-verify-signatures] SIGNER_UID: ${uid:-unknown}"
  if [[ "$in_keys" -ne 1 ]]; then
    echo "[maka-verify-signatures] ERROR: signing key is not a primary key in KEYS"
    fail=1
    continue
  fi
  echo "[maka-verify-signatures] GPG_GOOD: $artifact signed by a primary key in KEYS"
done

if [[ "$fail" -ne 0 ]]; then
  echo "[maka-verify-signatures] RESULT: FAIL"
  exit 1
fi
echo "[maka-verify-signatures] RESULT: PASS"
exit 0
