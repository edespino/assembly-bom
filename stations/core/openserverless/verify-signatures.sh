#!/usr/bin/env bash
# Re-run gpg --verify in a fresh keyring holding only KEYS_URL. Require one
# VALIDSIG from the key the vote names, and check that the staging path, tag
# and artifact names carry RELEASE_VERSION and RELEASE_CANDIDATE.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-verify-signatures] ERROR: this step is openserverless-only" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
# Discovery and extraction honour ARTIFACTS_DIR; this step reads only the
# default, so an override is refused rather than read from another place.
if [[ -n "${ARTIFACTS_DIR:-}" && "$ARTIFACTS_DIR" != "${NAME}-artifacts" ]]; then
  echo "[openserverless-verify-signatures] ERROR: ARTIFACTS_DIR override is not supported"
  exit 1
fi
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
if [[ -L "$ARTIFACT_PATH" || ! -d "$ARTIFACT_PATH" ]]; then
  echo "[openserverless-verify-signatures] ERROR: artifact directory is missing or a link"
  exit 1
fi
ART_REAL=$(cd "$ARTIFACT_PATH" && pwd -P)
SIGNING_KEY_ID="${SIGNING_KEY_ID:?Missing SIGNING_KEY_ID}"
KEYS_URL="${KEYS_URL:?Missing KEYS_URL}"
RELEASE_URL="${RELEASE_URL:?Missing RELEASE_URL}"
SOURCE_TAG="${SOURCE_TAG:?Missing SOURCE_TAG}"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
RELEASE_CANDIDATE="${RELEASE_CANDIDATE:?Missing RELEASE_CANDIDATE}"
P="[openserverless-verify-signatures]"

# The configured version and candidate must be the ones staged and tagged.
stage=${RELEASE_URL%/}
stage=${stage##*/}
if [[ "$stage" != "${RELEASE_VERSION}-incubating-${RELEASE_CANDIDATE}" ]]; then
  echo "$P ERROR: staging path ${stage} is not ${RELEASE_VERSION}-incubating-${RELEASE_CANDIDATE}"
  exit 1
fi
if [[ "$SOURCE_TAG" != "v${RELEASE_VERSION}-incubating-${RELEASE_CANDIDATE}" ]]; then
  echo "$P ERROR: SOURCE_TAG is not v${RELEASE_VERSION}-incubating-${RELEASE_CANDIDATE}"
  exit 1
fi
echo "$P Candidate: ${RELEASE_VERSION} ${RELEASE_CANDIDATE}"
want=$(printf '%s' "$SIGNING_KEY_ID" | tr '[:lower:]' '[:upper:]')
if [[ ! "$want" =~ ^[0-9A-F]{8}$ && ! "$want" =~ ^[0-9A-F]{16}$ ]]; then
  echo "[openserverless-verify-signatures] ERROR: SIGNING_KEY_ID must be 8 or 16 hex characters"
  exit 1
fi

# Each command is checked: this runs inside verify_one, which is called in
# an OR list where errexit does not apply.
digest_of() {
  local file=$1 raw
  raw=$(tr -d '\r' < "$file") || return 1
  if [[ "$raw" == *:* ]]; then
    raw=${raw##*:}
  elif [[ "$raw" == *=* ]]; then
    raw=${raw##*=}
  else
    raw=$(awk 'NF && !n++ { print $1 }' "$file") || return 1
  fi
  raw=${raw//[[:space:]]/}
  printf '%s' "$raw" | tr '[:upper:]' '[:lower:]'
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
curl -fsSL -o "$work/KEYS" "$KEYS_URL"
if ! gpg --batch --import "$work/KEYS" >/dev/null 2>&1; then
  echo "$P ERROR: KEYS import failed"
  exit 1
fi

# A regular file, not a link, directly inside the real artifact directory.
regular() {
  local dir
  [[ -f "$1" && ! -L "$1" && -r "$1" ]] || return 1
  dir=$(cd "$(dirname "$1")" && pwd -P) || return 1
  [[ "$dir" == "$ART_REAL" ]]
}

verify_one() {
  local file=$1 sig=$2 sha=$3 label=$4
  local expected actual status parsed parse_rc suffix
  echo "[openserverless-verify-signatures] Verifying $label"
  if ! regular "$file" || ! regular "$sig" || ! regular "$sha"; then
    echo "[openserverless-verify-signatures] ERROR: missing artifact, .asc, or .sha512 for $label"
    return 1
  fi
  if ! expected=$(digest_of "$sha"); then
    echo "$P ERROR: cannot read the .sha512 for $label"
    return 1
  fi
  if ! actual=$(sha512sum "$file"); then
    echo "$P ERROR: sha512sum failed for $label"
    return 1
  fi
  actual=${actual%% *}
  if [[ -z "$expected" || "$expected" != "$actual" ]]; then
    echo "[openserverless-verify-signatures] ERROR: SHA-512 mismatch for $label"
    return 1
  fi
  echo "[openserverless-verify-signatures] SHA-512 matched: $label"
  set +e
  status=$(gpg --batch --status-fd 1 --verify "$sig" "$file" 2>/dev/null)
  verify_rc=$?
  set -e
  if [[ "$verify_rc" -ne 0 ]]; then
    echo "$P ERROR: gpg --verify exited ${verify_rc} for $label"
    return 1
  fi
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

# Each manifest read on its own; the binary manifest may be empty, the
# source manifest may not.
read_manifest() {
  local f="$ARTIFACT_PATH/$1"
  if ! regular "$f"; then
    echo "$P ERROR: cannot read $1" >&2
    return 1
  fi
  sed '/^$/d' "$f"
}
src_list=$(read_manifest .discovered-src-artifacts) || exit 1
bin_list=$(read_manifest .discovered-bin-artifacts) || exit 1
if [[ -z "$src_list" ]]; then
  echo "$P ERROR: no discovered source artifact"
  exit 1
fi
artifacts=()
mapfile -t artifacts <<< "$src_list"
if [[ -n "$bin_list" ]]; then
  mapfile -t -O "${#artifacts[@]}" artifacts <<< "$bin_list"
fi
# Plain names of safe characters only (they are printed), each carrying
# RELEASE_VERSION as its own token: "-0.9.0-" or "-0.9.0." not "-0.9.01".
ver_re=${RELEASE_VERSION//./\\.}
for a in "${artifacts[@]}"; do
  if [[ ! "$a" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    echo "$P ERROR: artifact name is not a plain file name"
    exit 1
  fi
  if [[ ! "$a" =~ [-_]${ver_re}([-_]|\.[A-Za-z]) ]]; then
    echo "$P ERROR: artifact name does not carry version ${RELEASE_VERSION}: $a"
    exit 1
  fi
done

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
