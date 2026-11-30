#!/usr/bin/env bash
# The vote links a directory that also contains pypi/. Discover does not
# recurse. Verify those files outside the source extract.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "otava" ]]; then
  echo "[otava-verify-pypi] ERROR: this step is otava-only (NAME=${NAME})" >&2
  exit 1
fi

RELEASE_URL="${RELEASE_URL:?Missing RELEASE_URL}"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
SIGNING_KEY_ID="${SIGNING_KEY_ID:?Missing SIGNING_KEY_ID}"
want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')
out="${PARTS_DIR}/review-output/${NAME}/pypi"
mkdir -p "$out"

RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
files=(
  "apache_otava-${RELEASE_VERSION}-py3-none-any.whl"
  "apache_otava-${RELEASE_VERSION}.tar.gz"
)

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

fail=0
for name in "${files[@]}"; do
  echo "[otava-verify-pypi] Downloading $name"
  curl -fsSL -o "$out/$name" "${RELEASE_URL}/pypi/${name}"
  curl -fsSL -o "$out/${name}.asc" "${RELEASE_URL}/pypi/${name}.asc"
  curl -fsSL -o "$out/${name}.sha512" "${RELEASE_URL}/pypi/${name}.sha512"
  expected=$(digest_of "$out/${name}.sha512")
  actual=$(sha512sum "$out/$name" | awk '{print $1}' | tr '[:upper:]' '[:lower:]')
  if [[ -z "$expected" || "$expected" != "$actual" ]]; then
    echo "[otava-verify-pypi] ERROR: SHA-512 mismatch for $name"
    fail=1
    continue
  fi
  echo "[otava-verify-pypi] SHA-512 matched: $name"
  status=$(gpg --status-fd 1 --verify "$out/${name}.asc" "$out/$name" 2>/dev/null || true)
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
    echo "[otava-verify-pypi] ERROR: VALIDSIG primary suffix does not match the vote for $name"
    fail=1
    continue
  fi
  echo "[otava-verify-pypi] VALIDSIG matched the vote key id: $name"
done

if [[ "$fail" -ne 0 ]]; then
  echo "[otava-verify-pypi] RESULT: FAIL"
  exit 1
fi
echo "[otava-verify-pypi] RESULT: PASS"
echo "[otava-verify-pypi] pypi names do not contain incubating: ${files[*]}"
exit 0
