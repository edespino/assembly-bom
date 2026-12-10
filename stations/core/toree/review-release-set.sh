#!/usr/bin/env bash
# The call stages three dist/dev subdirectories: apache-toree/ (src and bin,
# found by discover from RELEASE_URL), apache-toree-pip/ and toree-pip/ (one
# pip sdist each, plus an egg-info directory). This step lists the candidate
# root, downloads both pip sdists with their .asc and .sha512, and prints the
# facts the review reads: sidecar types, members of each archive, jars,
# legal files, and the version inside each pip package. Signatures are the
# verify-signatures step. Findings are printed, not judged: the step fails
# only when an expected file is missing or unreadable.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
source "$HERE/common.sh"
toree_init review-release-set
RELEASE_ROOT="${RELEASE_ROOT:?Missing RELEASE_ROOT}"
RELEASE_CANDIDATE="${RELEASE_CANDIDATE:?Missing RELEASE_CANDIDATE}"
log "Candidate: ${RELEASE_VERSION} ${RELEASE_CANDIDATE}"
log "Root: $RELEASE_ROOT"

hrefs() {
  local page
  page=$(curl -fsSL "$1/") || return 1
  grep -oP 'href="\K[^"]+' <<< "$page" | grep -v '^\.\./$\|^/\|^?\|^http' || true
}
if ! root_list=$(hrefs "$RELEASE_ROOT"); then
  log "ERROR: cannot list $RELEASE_ROOT"
  exit 1
fi
while IFS= read -r e; do log "ROOT_ENTRY: $e"; done <<< "$root_list"
for sub in apache-toree "${PIP_SUBDIRS[@]}"; do
  if ! l=$(hrefs "$RELEASE_ROOT/$sub"); then
    log "ERROR: cannot list $sub/"
    exit 1
  fi
  while IFS= read -r e; do
    log "DIR_ENTRY: $sub/$e"
    case "$e" in
      *.md5|*.sha1|*.sha256) log "SIDECAR_EXTRA: $sub/$e" ;;
      */) log "STRAY_DIR: $sub/$e" ;;
    esac
  done <<< "$l"
done

mkdir -p "$PIP_PATH" "$OUT_DIR"
fail=0
for i in "${!PIP_SUBDIRS[@]}"; do
  sub=${PIP_SUBDIRS[$i]} f=${PIP_FILES[$i]}
  mkdir -p "$PIP_PATH/$sub"
  for x in "$f" "$f.asc" "$f.sha512"; do
    rm -f "$PIP_PATH/$sub/$x"
    if ! curl -fsSL -o "$PIP_PATH/$sub/$x" "$RELEASE_ROOT/$sub/$x"; then
      log "ERROR: cannot download $sub/$x"
      fail=1
    fi
  done
done
[[ "$fail" -eq 0 ]] || { log "RESULT: FAIL"; exit 1; }

# Members of each archive, written in full under OUT_DIR, summarized here.
summarize() {
  local label=$1 archive=$2 listing
  if ! listing=$(tar -tzf "$archive"); then
    log "ERROR: cannot list $label"
    return 1
  fi
  printf '%s\n' "$listing" > "$OUT_DIR/members-${label}.txt"
  log "MEMBERS: $label $(grep -c . <<< "$listing")"
  log "TOP: $label $(cut -d/ -f1 <<< "$listing" | sort -u | tr '\n' ' ')"
  local jars
  jars=$(grep -E '\.(jar|class|so|dll|dylib|exe|pyc|whl)$' <<< "$listing" || true)
  log "COMPILED_COUNT: $label $(grep -c . <<< "$jars" || true)"
  while IFS= read -r j; do [[ -n "$j" ]] && log "COMPILED: $label $j"; done <<< "$jars"
  for legal in LICENSE NOTICE DISCLAIMER DISCLAIMER-WIP; do
    if grep -qE "^[^/]+/${legal}$" <<< "$listing"; then
      log "LEGAL: $label $legal present"
    fi
  done
  local egg
  egg=$(grep -E '\.egg-info/' <<< "$listing" | cut -d/ -f1-2 | sort -u || true)
  [[ -n "$egg" ]] && log "EGG_INFO: $label $(tr '\n' ' ' <<< "$egg")"
  return 0
}
summarize src "$ARTIFACT_PATH/$SRC_ARCHIVE" || fail=1
summarize bin "$ARTIFACT_PATH/$BIN_ARCHIVE" || fail=1
for i in "${!PIP_SUBDIRS[@]}"; do
  sub=${PIP_SUBDIRS[$i]} f=${PIP_FILES[$i]}
  summarize "$sub" "$PIP_PATH/$sub/$f" || fail=1
  # The version the package declares, from PKG-INFO.
  pkg=$(tar -tzf "$PIP_PATH/$sub/$f" | grep -E '^[^/]+/PKG-INFO$' | head -n 1 || true)
  if [[ -n "$pkg" ]]; then
    tar -xzOf "$PIP_PATH/$sub/$f" "$pkg" | grep -E '^(Name|Version):' | sed "s|^|[toree-review-release-set] PKG_INFO: $sub |" || true
  else
    log "PKG_INFO: $sub none"
  fi
done

# Assembly jars: hash every copy so identical builds show as one digest.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for a in "bin:$ARTIFACT_PATH/$BIN_ARCHIVE" "apache-toree-pip:$PIP_PATH/apache-toree-pip/${PIP_FILES[0]}" "toree-pip:$PIP_PATH/toree-pip/${PIP_FILES[1]}"; do
  label=${a%%:*} archive=${a#*:}
  mkdir -p "$work/$label"
  tar -xzf "$archive" -C "$work/$label" --wildcards '*.jar' 2>/dev/null || true
  while IFS= read -r j; do
    [[ -z "$j" ]] && continue
    log "JAR_SHA256: $label $(basename "$j") $(sha256sum "$j" | awk '{print $1}')"
  done < <(find "$work/$label" -name '*.jar' -type f | sort)
done

[[ "$fail" -eq 0 ]] || { log "RESULT: FAIL"; exit 1; }
log "RESULT: PASS"
