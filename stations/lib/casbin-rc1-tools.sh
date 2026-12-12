#!/usr/bin/env bash
# Toolchain installs and the RAT 0.18 jar scan for the Casbin RC1 review.
# Sourced by stations/core/<name>/*.sh. Not a step by itself.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "[casbin-rc1] source this file from a station script" >&2
  exit 1
fi

casbin_rc1_stop_dnf() {
  echo "[casbin-rc1] STOP before dnf: $*" >&2
  exit 1
}

casbin_rc1_gpg_path() {
  local gpg_bin dir
  gpg_bin="${GPG_BIN:-}"
  if [[ -z "$gpg_bin" ]]; then
    gpg_bin=$(command -v gpg || true)
  fi
  if [[ -n "$gpg_bin" ]]; then
    dir=$(dirname "$gpg_bin")
    export PATH="${dir}:/opt/go/bin:/usr/local/bin:${PATH}"
  else
    export PATH="/opt/go/bin:/usr/local/bin:${PATH}"
  fi
}

casbin_rc1_require_name() {
  local want=$1
  if [[ "${NAME:-}" != "$want" ]]; then
    echo "[casbin-rc1] NAME must be ${want}" >&2
    exit 1
  fi
  if [[ -z "${HOME:-}" || "$HOME" == "/" ]]; then
    echo "[casbin-rc1] HOME is unset" >&2
    exit 1
  fi
}

# Source archives and reviewed trees are one to one. A dot-prefixed
# directory is not a reviewed tree: category X, RAT, tag comparison,
# and compliance skip those names. Zero hidden directories, and the
# visible directory count equals the source manifest.
casbin_rc1_require_reviewed_trees() {
  local parts component_dir path listing dir base visible=0 hidden=0 src_count=0 line
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  component_dir="${parts}/${NAME}"
  if [[ ! -d "$component_dir" ]]; then
    echo "[casbin-rc1] no extract directory for ${NAME}" >&2
    return 1
  fi
  path=$(casbin_rc1_artifacts_path)
  casbin_rc1_load_manifest "${path}/.discovered-src-artifacts" || return 1
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    src_count=$((src_count + 1))
  done <<< "$casbin_rc1_manifest_body"
  if [[ "$src_count" -lt 1 ]]; then
    echo "[casbin-rc1] discovery manifests list no source artifacts" >&2
    return 1
  fi
  if ! listing=$(find "$component_dir" -mindepth 1 -maxdepth 1 -type d -print | sort); then
    echo "[casbin-rc1] find failed under ${component_dir}" >&2
    return 1
  fi
  TREE=""
  while IFS= read -r dir; do
    [[ -z "$dir" ]] && continue
    base=$(basename -- "$dir")
    case "$base" in
      .*)
        hidden=$((hidden + 1))
        ;;
      *)
        visible=$((visible + 1))
        TREE=$dir
        ;;
    esac
  done <<< "$listing"
  if [[ "$hidden" -ne 0 ]]; then
    echo "[casbin-rc1] dot-prefixed extract directory is not reviewed" >&2
    TREE=""
    return 1
  fi
  if [[ "$visible" -ne "$src_count" ]]; then
    echo "[casbin-rc1] source archives ${src_count} do not match reviewed trees ${visible}" >&2
    TREE=""
    return 1
  fi
  if [[ "$visible" -ne 1 ]]; then
    echo "[casbin-rc1] expected one extracted tree, found ${visible}" >&2
    TREE=""
    return 1
  fi
  return 0
}

casbin_rc1_one_tree() {
  casbin_rc1_require_reviewed_trees || exit 1
}

casbin_rc1_fresh_tree() {
  local out
  if ! out=$(cd "$TREE" && find . \( -name target -o -type l \) -print); then
    echo "[casbin-rc1] find failed in the extract" >&2
    exit 1
  fi
  if [[ -n "$out" ]]; then
    echo "[casbin-rc1] extract is not a fresh tree" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
}

casbin_rc1_need() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      casbin_rc1_stop_dnf "missing command ${cmd}"
    fi
  done
}

# The checksum command must succeed. The file is hashed on stdin.
# GNU prints one record, "hex  -", and a record for another path
# is not this file. A failing command that still prints the pinned
# digest is not a match. This function is called from a conditional,
# so the status is checked here.
casbin_rc1_verify() {
  local file=$1 algo=$2 want=$3 line="" got="" rc=0 hex
  case "$algo" in
    sha256) hex='^[0-9a-f]{64}$' ;;
    sha512) hex='^[0-9a-f]{128}$' ;;
    *) echo "[casbin-rc1] unknown digest ${algo}" >&2; exit 1 ;;
  esac
  line=$("${algo}sum" < "$file") && rc=0 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "[casbin-rc1] checksum command failed $(basename "$file")" >&2
    return 1
  fi
  if [[ "$line" == *$'\n'* || -z "$line" ]]; then
    echo "[casbin-rc1] checksum output is not one digest $(basename "$file")" >&2
    return 1
  fi
  got=${line%%[[:space:]]*}
  if [[ ! "$got" =~ $hex || "$line" != "${got}  -" ]]; then
    echo "[casbin-rc1] checksum output is not one digest $(basename "$file")" >&2
    return 1
  fi
  if [[ "$got" != "$want" ]]; then
    echo "[casbin-rc1] checksum mismatch $(basename "$file")" >&2
    echo "[casbin-rc1] got ${got}" >&2
    return 1
  fi
}

# A manifest or an archive pair must be a regular file. A symlink is not
# a pass: generic key policy lists signatures with find -type f and skips
# the link, then another regular signature in the directory can pass.
casbin_rc1_regular_file() {
  local file=$1
  if [[ -L "$file" || ! -f "$file" ]]; then
    echo "[casbin-rc1] not a regular file: ${file}" >&2
    exit 1
  fi
}

casbin_rc1_manifest_file() {
  local file=$1
  casbin_rc1_regular_file "$file"
  if [[ ! -r "$file" ]]; then
    echo "[casbin-rc1] discovery manifest cannot be read: ${file}" >&2
    exit 1
  fi
}

# One URL path segment. A slash, a query, a fragment, or a curl glob
# character is not a file name. "nested/archive.tar.gz" is not a
# manifest entry.
casbin_rc1_name_is_safe() {
  local name=$1
  case "$name" in
    ""|*/*|*..*|..|*' '*|*$'\n'*|*$'\t'*)
      return 1
      ;;
  esac
  [[ "$name" =~ ^[A-Za-z0-9._+-]+$ ]]
}

# Generic discover's directory listing keeps the href and passes it to
# curl -o. A slash in that href writes outside the artifact directory.
# A signature or checksum href is not an archive name.
casbin_rc1_href_is_archive() {
  local name=${1,,}
  local path=${name%%[?#]*}
  case "$path" in
    *.asc|*.sha|*.sha256|*.sha512|*.md5|*.sha1) return 1 ;;
  esac
  case "$path" in
    *.tar.gz|*.tgz|*.tar.bz2|*.tbz2|*.tar.xz|*.txz|*.zip) return 0 ;;
  esac
  case "$name" in
    *.tar.gz|*.tgz|*.tar.bz2|*.tbz2|*.tar.xz|*.txz|*.zip) return 0 ;;
  esac
  return 1
}

# One tag, starting at '<'. A '>' inside a quoted attribute does not
# end the tag. An unclosed quote or a missing '>' fails. The tag text
# is intact, including a newline inside an attribute.
casbin_rc1_take_tag() {
  local rest=$1 i=1 n char quote="" tag="<"
  n=${#rest}
  [[ "${rest:0:1}" == "<" ]] || return 1
  while [[ "$i" -lt "$n" ]]; do
    char=${rest:i:1}
    tag+="$char"
    if [[ -n "$quote" ]]; then
      if [[ "$char" == "$quote" ]]; then
        quote=""
      fi
    else
      case "$char" in
        '"') quote='"' ;;
        "'") quote="'" ;;
        '>')
          printf '%s' "$tag"
          return 0
          ;;
      esac
    fi
    i=$((i + 1))
  done
  return 1
}

# Href values from one anchor tag. Attributes are read in order.
# A quoted value is not scanned for another href. A tag with no
# href yields nothing. An unclosed quote fails.
casbin_rc1_tag_hrefs() {
  local tag=$1 rest char quote name value lower
  rest=${tag#<[aA]}
  rest=${rest%>}
  while [[ -n "$rest" ]]; do
    case "${rest:0:1}" in
      [[:space:]]) rest=${rest:1}; continue ;;
    esac
    name=""
    while [[ -n "$rest" ]]; do
      char=${rest:0:1}
      case "$char" in
        [[:space:]]|"=") break ;;
        *) name+="$char"; rest=${rest:1} ;;
      esac
    done
    if [[ -z "$name" ]]; then
      return 1
    fi
    while [[ -n "$rest" && "${rest:0:1}" == [[:space:]] ]]; do
      rest=${rest:1}
    done
    if [[ "${rest:0:1}" != "=" ]]; then
      continue
    fi
    rest=${rest:1}
    while [[ -n "$rest" && "${rest:0:1}" == [[:space:]] ]]; do
      rest=${rest:1}
    done
    if [[ -z "$rest" ]]; then
      return 1
    fi
    char=${rest:0:1}
    value=""
    case "$char" in
      '"'|"'")
        quote=$char
        rest=${rest:1}
        while [[ -n "$rest" && "${rest:0:1}" != "$quote" ]]; do
          value+="${rest:0:1}"
          rest=${rest:1}
        done
        if [[ "${rest:0:1}" != "$quote" ]]; then
          return 1
        fi
        rest=${rest:1}
        ;;
      *)
        while [[ -n "$rest" ]]; do
          char=${rest:0:1}
          case "$char" in
            [[:space:]]) break ;;
            *) value+="$char"; rest=${rest:1} ;;
          esac
        done
        ;;
    esac
    lower=${name,,}
    if [[ "$lower" == "href" ]]; then
      # A newline would be a second record after this value is printed.
      # The href is one value, or the page fails.
      case "$value" in
        *$'\n'*|*$'\r'*) return 1 ;;
      esac
      printf '%s\n' "$value"
    fi
  done
}

# Every anchor href in one listing body. Tags and comments are read
# as themselves. A quoted attribute and a comment are not anchors.
# Each href is one intact value. A tag or comment that cannot be
# closed fails the page.
casbin_rc1_listing_hrefs() {
  local page=$1 rest tag name from_tag href
  rest=$page
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == "<!--"* ]]; then
      if [[ "$rest" != *"-->"* ]]; then
        return 1
      fi
      rest=${rest#*-->}
      continue
    fi
    if [[ "$rest" == "<"* ]]; then
      if ! tag=$(casbin_rc1_take_tag "$rest"); then
        return 1
      fi
      if [[ "$rest" != "$tag"* ]]; then
        return 1
      fi
      rest=${rest#"$tag"}
      name=${tag:1}
      name=${name%%[[:space:]>/]*}
      if [[ "$name" == [aA] ]]; then
        if ! from_tag=$(casbin_rc1_tag_hrefs "$tag"); then
          return 1
        fi
        while IFS= read -r href || [[ -n "${href:-}" ]]; do
          [[ -z "$href" ]] && continue
          case "$href" in
            *$'\n'*|*$'\r'*) return 1 ;;
          esac
          printf '%s\n' "$href"
        done <<< "$from_tag"
      fi
      continue
    fi
    if [[ "$rest" != *"<"* ]]; then
      break
    fi
    rest=${rest#*<}
    rest="<${rest}"
  done
}

# A failed fetch is a failure. An empty body is not a successful page.
casbin_rc1_http_body_ok() {
  local url=$1 body
  if command -v curl >/dev/null 2>&1; then
    body=$(curl -g -fsS --max-time 60 -- "$url") || {
      echo "[casbin-rc1] listing fetch failed: ${url}" >&2
      return 1
    }
  elif command -v wget >/dev/null 2>&1; then
    body=$(wget -q -O - -- "$url") || {
      echo "[casbin-rc1] listing fetch failed: ${url}" >&2
      return 1
    }
  else
    echo "[casbin-rc1] listing tool is missing" >&2
    return 1
  fi
  printf '%s' "$body"
}

# The one archive list from one listing body. Every anchor href is
# read. Each archive href must already be one file name, and the
# sidecar names must be file names too. An unsafe href fails.
# The caller downloads this list and does not parse the page again.
casbin_rc1_listing_archives() {
  local page=$1 hrefs href saw=0 out=""
  if ! hrefs=$(casbin_rc1_listing_hrefs "$page"); then
    echo "[casbin-rc1] listing anchors could not be read" >&2
    return 1
  fi
  while IFS= read -r href || [[ -n "${href:-}" ]]; do
    [[ -z "$href" ]] && continue
    if ! casbin_rc1_href_is_archive "$href"; then
      continue
    fi
    if ! casbin_rc1_name_is_safe "$href" \
      || ! casbin_rc1_name_is_safe "${href}.asc" \
      || ! casbin_rc1_name_is_safe "${href}.sha512"; then
      echo "[casbin-rc1] listing entry is not a file name: ${href}" >&2
      return 1
    fi
    saw=1
    out+="${href}"$'\n'
  done <<< "$hrefs"
  if [[ "$saw" -ne 1 ]]; then
    echo "[casbin-rc1] listing has no archives" >&2
    return 1
  fi
  printf '%s' "$out"
}

# The opened path is the owned artifact directory plus one file name.
casbin_rc1_output_file() {
  local name=$1 dir dest parts
  if ! casbin_rc1_name_is_safe "$name"; then
    echo "[casbin-rc1] output name is not a file name: ${name}" >&2
    return 1
  fi
  dir=$(casbin_rc1_artifacts_path)
  mkdir -p -- "$dir" || return 1
  dir=$(cd "$dir" && pwd -P) || return 1
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  parts=$(cd "$parts" && pwd -P) || return 1
  if [[ "$dir" != "${parts}/${NAME}-artifacts" ]]; then
    echo "[casbin-rc1] artifact directory is not owned by ${NAME}" >&2
    return 1
  fi
  dest="${dir}/${name}"
  if [[ "${dest#"${dir}/"}" != "$name" ]]; then
    echo "[casbin-rc1] output path escapes ${dir}" >&2
    return 1
  fi
  printf '%s\n' "$dest"
}

casbin_rc1_download_name() {
  local url=$1 name=$2 dest
  dest=$(casbin_rc1_output_file "$name") || return 1
  if command -v curl >/dev/null 2>&1; then
    curl -g -fsS --max-time 120 -o "$dest" -- "${url}/${name}" || return 1
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$dest" -- "${url}/${name}" || return 1
  else
    echo "[casbin-rc1] listing tool is missing" >&2
    return 1
  fi
}

# One directory listing, at the release URL with one trailing slash.
# Anchor tags are read with quote-aware attributes. Comments and
# other tags are not anchors. The validated archive list is the
# download list. A nested href fails. The bare URL is not fetched.
# The artifact directory is removed only after that list is accepted.
casbin_rc1_discover_release() {
  local url page names name dir srcs bins
  url="${RELEASE_URL:-}"
  if [[ -z "$url" ]]; then
    echo "[casbin-rc1] RELEASE_URL is empty" >&2
    exit 1
  fi
  while [[ "$url" == */ ]]; do
    url=${url%/}
  done
  page=$(casbin_rc1_http_body_ok "${url}/") || exit 1
  if [[ -z "$page" ]]; then
    echo "[casbin-rc1] listing is empty" >&2
    exit 1
  fi
  names=$(casbin_rc1_listing_archives "$page") || exit 1
  if [[ -z "${names//$'\n'/}" ]]; then
    echo "[casbin-rc1] listing has no archives" >&2
    exit 1
  fi
  casbin_rc1_clear_artifact_dir
  srcs=""
  bins=""
  while IFS= read -r name || [[ -n "${name:-}" ]]; do
    [[ -z "$name" ]] && continue
    casbin_rc1_download_name "$url" "$name" || exit 1
    casbin_rc1_download_name "$url" "${name}.asc" || exit 1
    casbin_rc1_download_name "$url" "${name}.sha512" || exit 1
    dir=$(casbin_rc1_output_file "$name") || exit 1
    casbin_rc1_verify_archive_sha512 "$dir" || exit 1
    case "$name" in
      *-src.*|*-source.*) srcs="${srcs}${name}"$'\n' ;;
      *) bins="${bins}${name}"$'\n' ;;
    esac
  done <<< "$names"
  dir=$(casbin_rc1_artifacts_path)
  printf '%s' "$srcs" > "${dir}/.discovered-src-artifacts"
  printf '%s' "$bins" > "${dir}/.discovered-bin-artifacts"
}

# Generic key policy lists signatures with find -type f and does not
# enter a symlinked directory. The archive and its .asc must be direct
# regular files in that walk, or the manifest entry is not verified.
casbin_rc1_require_listed_file() {
  local path=$1 name=$2 listed entry base found=0
  if ! listed=$(find "$path" -mindepth 1 -maxdepth 1 -type f -print); then
    echo "[casbin-rc1] cannot list ${path}" >&2
    exit 1
  fi
  while IFS= read -r entry || [[ -n "${entry:-}" ]]; do
    [[ -z "$entry" ]] && continue
    base=${entry##*/}
    if [[ "$base" == "$name" ]]; then
      found=1
    fi
  done <<< "$listed"
  if [[ "$found" -ne 1 ]]; then
    echo "[casbin-rc1] manifest file is outside the key policy walk: ${name}" >&2
    exit 1
  fi
}

casbin_rc1_artifact_name_ok() {
  if ! casbin_rc1_name_is_safe "$1"; then
    echo "[casbin-rc1] discovered artifact name is not a file name" >&2
    exit 1
  fi
}

casbin_rc1_artifacts_path() {
  local parts dir
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  dir="${ARTIFACTS_DIR:-${NAME}-artifacts}"
  case "$dir" in
    ""|/*|*..*|*' '*|*$'\n'*|*$'\t'*)
      echo "[casbin-rc1] ARTIFACTS_DIR is not one relative directory" >&2
      exit 1
      ;;
  esac
  case "$dir" in
    *[!A-Za-z0-9._-]*)
      echo "[casbin-rc1] ARTIFACTS_DIR has unsafe characters" >&2
      exit 1
      ;;
  esac
  # Only this component's own artifact directory may be removed.
  # review-output, stations, and another component's extract are not it.
  if [[ "$dir" != "${NAME}-artifacts" ]]; then
    echo "[casbin-rc1] artifact directory is not owned by ${NAME}" >&2
    exit 1
  fi
  printf '%s\n' "${parts}/${dir}"
}

# Generic discover reuses an archive, a signature, or a checksum when
# that filename is already present. Remove the artifact directory so
# the next discovery writes all three together. Later stations read
# this same path.
# The extract directory is $PARTS_DIR/$NAME. An artifact directory of
# that same path is removed when extract clears the component, which
# drops the verified downloads. Reject the overlap before any removal.
casbin_rc1_reject_artifact_overlap() {
  local parts art comp resolved_art resolved_comp
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  art=$(casbin_rc1_artifacts_path)
  comp="${parts}/${NAME}"
  # Discovery may unlink an owned symlink without following it.
  # Extraction rejects that symlink before it clears the component.
  if [[ "$art" == "$comp" || "$art" == "$comp"/* || "$comp" == "$art"/* ]]; then
    echo "[casbin-rc1] artifact directory overlaps the extract directory" >&2
    exit 1
  fi
  if [[ -d "$art" && ! -L "$art" && -d "$comp" && ! -L "$comp" ]]; then
    resolved_art=$(cd "$art" && pwd -P) || exit 1
    resolved_comp=$(cd "$comp" && pwd -P) || exit 1
    if [[ "$resolved_art" == "$resolved_comp" || "$resolved_art" == "$resolved_comp"/* || "$resolved_comp" == "$resolved_art"/* ]]; then
      echo "[casbin-rc1] artifact directory overlaps the extract directory" >&2
      exit 1
    fi
  fi
}

casbin_rc1_clear_artifact_dir() {
  local path parts resolved
  casbin_rc1_reject_artifact_overlap
  path=$(casbin_rc1_artifacts_path)
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  mkdir -p -- "$parts" || {
    echo "[casbin-rc1] cannot create ${parts}" >&2
    exit 1
  }
  parts=$(cd "$parts" && pwd -P) || exit 1
  if [[ -L "$path" ]]; then
    rm -- "$path" || exit 1
  elif [[ -d "$path" ]]; then
    resolved=$(cd "$path" && pwd -P) || exit 1
    # Remove only the owned directory itself. A different canonical
    # path is an unrelated target, including one reached through a
    # parent symlink.
    if [[ "$resolved" != "${parts}/${NAME}-artifacts" ]]; then
      echo "[casbin-rc1] artifact directory is not owned by ${NAME}" >&2
      exit 1
    fi
    rm -rf -- "$path" || exit 1
  elif [[ -e "$path" ]]; then
    rm -f -- "$path" || exit 1
  fi
  if [[ -e "$path" || -L "$path" ]]; then
    echo "[casbin-rc1] artifact directory still exists: ${path}" >&2
    exit 1
  fi
}

# Read a whole manifest before any entry is accepted. A failed read is not
# EOF, including a failure after a line that was already valid.
casbin_rc1_load_manifest() {
  local file=$1
  casbin_rc1_manifest_file "$file"
  if ! casbin_rc1_manifest_body=$(cat -- "$file"); then
    echo "[casbin-rc1] cannot read ${file}" >&2
    return 1
  fi
}

casbin_rc1_take_manifest() {
  local path=$1 base=$2 file name
  file="${path}/${base}"
  casbin_rc1_load_manifest "$file"
  while IFS= read -r name || [[ -n "${name:-}" ]]; do
    [[ -z "$name" ]] && continue
    casbin_rc1_artifact_name_ok "$name"
    casbin_rc1_regular_file "${path}/${name}"
    casbin_rc1_regular_file "${path}/${name}.asc"
    casbin_rc1_require_listed_file "$path" "$name"
    casbin_rc1_require_listed_file "$path" "${name}.asc"
    casbin_rc1_note_count=$((casbin_rc1_note_count + 1))
  done <<< "$casbin_rc1_manifest_body"
}

# Generic policy compares the signer only when SIGNING_KEY_ID is nonempty.
# Require the pin here so an empty pin cannot reach that step.
casbin_rc1_require_signer_pin() {
  local pin=${SIGNING_KEY_ID:-}
  if [[ ! "$pin" =~ ^([0-9A-Fa-f]{8}|[0-9A-Fa-f]{16})$ ]]; then
    echo "[casbin-rc1] SIGNING_KEY_ID must be 8 or 16 hex characters" >&2
    exit 1
  fi
}

# Point generic key policy at the directory discover and extract share.
# Every manifest entry needs its archive and its .asc in that directory.
# A signature in any other directory cannot satisfy this step.
# Generic policy reads KEY_POLICY_DIRS as a newline-separated list.
# The value is the one canonical artifact directory, with no break.
casbin_rc1_bind_discovered_signatures() {
  local path parts resolved casbin_rc1_note_count=0
  casbin_rc1_require_signer_pin
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  case "$parts" in
    *$'\n'*|*$'\r'*)
      echo "[casbin-rc1] PARTS_DIR is not one directory" >&2
      exit 1
      ;;
  esac
  path=$(casbin_rc1_artifacts_path)
  case "$path" in
    *$'\n'*|*$'\r'*)
      echo "[casbin-rc1] artifact directory is not one directory" >&2
      exit 1
      ;;
  esac
  if [[ ! -d "$parts" || -L "$path" || ! -d "$path" ]]; then
    echo "[casbin-rc1] artifact directory is not a real directory" >&2
    exit 1
  fi
  parts=$(cd -- "$parts" && pwd -P) || exit 1
  resolved=$(cd -- "$path" && pwd -P) || exit 1
  if [[ "$resolved" != "${parts}/${NAME}-artifacts" ]]; then
    echo "[casbin-rc1] artifact directory is not owned by ${NAME}" >&2
    exit 1
  fi
  case "$resolved" in
    *$'\n'*|*$'\r'*)
      echo "[casbin-rc1] artifact directory is not one directory" >&2
      exit 1
      ;;
  esac
  casbin_rc1_take_manifest "$resolved" ".discovered-src-artifacts"
  casbin_rc1_take_manifest "$resolved" ".discovered-bin-artifacts"
  if [[ "$casbin_rc1_note_count" -lt 1 ]]; then
    echo "[casbin-rc1] discovery manifests list no artifacts" >&2
    exit 1
  fi
  KEY_POLICY_DIRS=$resolved
  export KEY_POLICY_DIRS
}

# Remove $root/$name. A symlink is unlinked and its target is left alone.
# A directory is removed only when its canonical path is that child.
casbin_rc1_reset_child() {
  local root=$1 name=$2 dest resolved
  [[ -d "$root" ]] || {
    echo "[casbin-rc1] parent is not a directory: ${root}" >&2
    exit 1
  }
  root=$(cd "$root" && pwd -P) || exit 1
  case "$name" in
    ""|/*|*/*|*..*|*' '*)
      echo "[casbin-rc1] path is not one directory name" >&2
      exit 1
      ;;
  esac
  dest="${root}/${name}"
  if [[ -L "$dest" ]]; then
    rm -- "$dest" || return 1
  elif [[ -d "$dest" ]]; then
    resolved=$(cd "$dest" && pwd -P) || return 1
    if [[ "$resolved" != "$dest" ]]; then
      echo "[casbin-rc1] directory escapes ${root}: ${name}" >&2
      return 1
    fi
    rm -rf -- "$dest" || return 1
  elif [[ -e "$dest" ]]; then
    rm -f -- "$dest" || return 1
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "[casbin-rc1] could not remove ${dest}" >&2
    return 1
  fi
  return 0
}

casbin_rc1_clear_component_dir() {
  local parts
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  mkdir -p "$parts"
  casbin_rc1_reset_child "$parts" "$NAME"
}

casbin_rc1_publish_tree() {
  local root=$1 name=$2 staged=$3 dest
  if [[ -L "$staged" || ! -d "$staged" ]]; then
    echo "[casbin-rc1] staged tree is not a directory" >&2
    return 1
  fi
  casbin_rc1_reset_child "$root" "$name" || return 1
  root=$(cd "$root" && pwd -P) || return 1
  dest="${root}/${name}"
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "[casbin-rc1] destination still exists: ${dest}" >&2
    return 1
  fi
  mv -- "$staged" "$dest" || return 1
  if [[ -L "$dest" || ! -d "$dest" ]]; then
    echo "[casbin-rc1] published tree is not a directory: ${dest}" >&2
    return 1
  fi
  return 0
}

casbin_rc1_publish_file() {
  local root=$1 dirname=$2 filename=$3 staged=$4 dest
  if [[ -L "$staged" || ! -f "$staged" ]]; then
    echo "[casbin-rc1] staged file is not a regular file" >&2
    exit 1
  fi
  case "$filename" in
    ""|/*|*/*|*..*)
      echo "[casbin-rc1] staged file name is not one file name" >&2
      exit 1
      ;;
  esac
  casbin_rc1_reset_child "$root" "$dirname" || return 1
  root=$(cd "$root" && pwd -P) || return 1
  mkdir -p "${root}/${dirname}" || return 1
  dest="${root}/${dirname}/${filename}"
  if [[ -e "$dest" || -L "$dest" ]]; then
    rm -f -- "$dest" || return 1
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "[casbin-rc1] destination still exists: ${dest}" >&2
    return 1
  fi
  mv -- "$staged" "$dest" || return 1
  return 0
}

casbin_rc1_extract_abort() {
  local stage=${1:-}
  shift || true
  if [[ $# -gt 0 ]]; then
    echo "[casbin-rc1] $*" >&2
  fi
  if [[ -n "$stage" ]]; then
    rm -rf -- "$stage" || true
  fi
  casbin_rc1_clear_component_dir || true
  exit 1
}

casbin_rc1_unpack_one() {
  local archive=$1 dest=$2
  case "$archive" in
    *.tar.gz|*.tgz)
      tar -xzf "$archive" -C "$dest" || return 1
      ;;
    *.tar.bz2|*.tbz2)
      tar -xjf "$archive" -C "$dest" || return 1
      ;;
    *.tar.xz|*.txz)
      tar -xJf "$archive" -C "$dest" || return 1
      ;;
    *.zip)
      unzip -q "$archive" -d "$dest" || return 1
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}

# Unpack one manifest into empty per-archive directories. A name that is
# already present is a failure, not a skipped archive.
casbin_rc1_extract_names() {
  local path=$1 component_dir=$2 parts=$3 body=$4
  local line archive stage listing top count links base name
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    if ! casbin_rc1_name_is_safe "$line"; then
      casbin_rc1_extract_abort "" "discovered artifact name is not a file name"
    fi
    archive="${path}/${line}"
    if [[ -L "$archive" || ! -f "$archive" ]]; then
      casbin_rc1_extract_abort "" "not a regular file: ${line}"
    fi
    stage=$(mktemp -d "${parts}/casbin-extract.XXXXXX") || casbin_rc1_extract_abort "" "cannot create a staging directory"
    if ! casbin_rc1_unpack_one "$archive" "$stage"; then
      casbin_rc1_extract_abort "$stage" "unpack failed: ${line}"
    fi
    if ! listing=$(find "$stage" -mindepth 1 -maxdepth 1 -print | sort); then
      casbin_rc1_extract_abort "$stage" "cannot list ${line}"
    fi
    count=0
    top=""
    while IFS= read -r name; do
      [[ -z "$name" ]] && continue
      count=$((count + 1))
      top=$name
    done <<< "$listing"
    if [[ "$count" -ne 1 || -z "$top" || -L "$top" || ! -d "$top" ]]; then
      casbin_rc1_extract_abort "$stage" "archive does not contain one top directory: ${line}"
    fi
    if ! links=$(find "$top" -type l -print); then
      casbin_rc1_extract_abort "$stage" "cannot search ${line} for symlinks"
    fi
    if [[ -n "$links" ]]; then
      casbin_rc1_extract_abort "$stage" "archive contains a symlink: ${line}"
    fi
    base=$(basename -- "$top")
    case "$base" in
      ""|.|..|.*|*/*|*' '*)
        casbin_rc1_extract_abort "$stage" "archive root name is not one directory name: ${line}"
        ;;
    esac
    if [[ -e "${component_dir}/${base}" || -L "${component_dir}/${base}" ]]; then
      casbin_rc1_extract_abort "$stage" "extract directory already exists: ${base}"
    fi
    if ! mv -- "$top" "${component_dir}/${base}"; then
      casbin_rc1_extract_abort "$stage" "cannot publish ${base}"
    fi
    rm -rf -- "$stage" || casbin_rc1_extract_abort "" "cannot remove staging directory"
  done <<< "$body"
}

# Extraction reads the manifests from the artifact directory after it
# removes the previous extract. The artifact directory must already be
# the real NAME-artifacts child. A symlink is left in place.
casbin_rc1_require_real_artifact_dir() {
  local path parts resolved
  path=$(casbin_rc1_artifacts_path)
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  if [[ ! -d "$parts" ]]; then
    echo "[casbin-rc1] artifact directory is not a real directory" >&2
    exit 1
  fi
  parts=$(cd "$parts" && pwd -P) || exit 1
  if [[ -L "$path" || ! -d "$path" ]]; then
    echo "[casbin-rc1] artifact directory is not a real directory" >&2
    exit 1
  fi
  resolved=$(cd "$path" && pwd -P) || exit 1
  if [[ "$resolved" != "${parts}/${NAME}-artifacts" ]]; then
    echo "[casbin-rc1] artifact directory is not owned by ${NAME}" >&2
    exit 1
  fi
}

casbin_rc1_extract_discovered() {
  local path parts component_dir src_body bin_body line src_count=0
  casbin_rc1_require_real_artifact_dir
  casbin_rc1_reject_artifact_overlap
  path=$(casbin_rc1_artifacts_path)
  parts="${PARTS_DIR:-$HOME/bom-parts}"
  component_dir="${parts}/${NAME}"
  # Checksums fail closed before the previous extract is removed.
  casbin_rc1_verify_discovered_checksums "$path" ".discovered-src-artifacts" || exit 1
  casbin_rc1_verify_discovered_checksums "$path" ".discovered-bin-artifacts" || exit 1
  casbin_rc1_clear_component_dir || casbin_rc1_extract_abort "" "cannot remove a previous extract"
  mkdir -p -- "$component_dir" || casbin_rc1_extract_abort "" "cannot create the extract directory"
  casbin_rc1_load_manifest "${path}/.discovered-src-artifacts" || casbin_rc1_extract_abort "" "cannot read the source manifest"
  src_body=$casbin_rc1_manifest_body
  casbin_rc1_load_manifest "${path}/.discovered-bin-artifacts" || casbin_rc1_extract_abort "" "cannot read the binary manifest"
  bin_body=$casbin_rc1_manifest_body
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    src_count=$((src_count + 1))
  done <<< "$src_body"
  if [[ "$src_count" -lt 1 ]]; then
    casbin_rc1_extract_abort "" "discovery manifests list no source artifacts"
  fi
  casbin_rc1_extract_names "$path" "$component_dir" "$parts" "$src_body"
  casbin_rc1_extract_names "$path" "$component_dir" "$parts" "$bin_body"
  casbin_rc1_require_reviewed_trees || casbin_rc1_extract_abort ""
}

# The release URL path must carry the pinned version as one complete dotted
# token. The last path segment must carry the pinned candidate. The token is
# the whole dotted number: 2.9.0 does not match 1.2.9.0, 2.9.0.1, a1.2.9.0,
# or 2.9.0.1b. The authority is not a path. A URL with no path fails.
casbin_rc1_release_url_path() {
  local url=$1 rest after path
  rest=${url%%\?*}
  rest=${rest%%#*}
  case "$rest" in
    *://*) ;;
    *) return 1 ;;
  esac
  after=${rest#*://}
  case "$after" in
    */*) path=${after#*/} ;;
    *) return 1 ;;
  esac
  while [[ "$path" == */ ]]; do
    path=${path%/}
  done
  [[ -n "$path" ]] || return 1
  printf '%s\n' "$path"
}

casbin_rc1_token_in() {
  local text=$1 token=$2 escaped re
  escaped=$(printf '%s' "$token" | sed 's/\./\\./g')
  re="(^|[^0-9A-Za-z])${escaped}([^0-9A-Za-z]|\$)"
  [[ "$text" =~ $re ]]
}

# Enumerate each maximal dotted number without consuming the character
# that separates two of them. Then require a non-letter, non-digit,
# non-dot neighbor on each side and exact equality with the pin.
# 2.9.0 matches pycasbin-1.0-2.9.0-incubating-rc1. It does not match
# a1.2.9.0, 2.9.0.1b, or a token glued to a letter.
casbin_rc1_version_token_eq() {
  local text=$1 version=$2 rest token head after prev next found=0
  rest=$text
  while [[ "$rest" =~ [0-9]+(\.[0-9]+)+ ]]; do
    token=${BASH_REMATCH[0]}
    [[ -n "$token" ]] || break
    head=${rest%%"$token"*}
    after=${rest#*"$token"}
    if [[ "$after" == "$rest" ]]; then
      break
    fi
    prev=""
    next=""
    if [[ -n "$head" ]]; then
      prev=${head: -1}
    fi
    if [[ -n "$after" ]]; then
      next=${after:0:1}
    fi
    case "$prev" in
      ""|[!0-9A-Za-z.])
        case "$next" in
          ""|[!0-9A-Za-z.])
            if [[ "$token" == "$version" ]]; then
              found=1
            fi
            ;;
        esac
        ;;
    esac
    rest=$after
  done
  [[ "$found" -eq 1 ]]
}

casbin_rc1_require_release_pins() {
  local version candidate url path base file line count=0
  version=${RELEASE_VERSION:-}
  candidate=${RELEASE_CANDIDATE:-}
  url=${RELEASE_URL:-}
  case "$version" in
    ""|.*|*.|*..*|*[!0-9.]*)
      echo "[casbin-rc1] RELEASE_VERSION is not a dotted number" >&2
      exit 1
      ;;
  esac
  case "$candidate" in
    ""|*[!A-Za-z0-9]*)
      echo "[casbin-rc1] RELEASE_CANDIDATE is not a token" >&2
      exit 1
      ;;
  esac
  if [[ -z "$url" ]]; then
    echo "[casbin-rc1] RELEASE_URL is empty" >&2
    exit 1
  fi
  if ! path=$(casbin_rc1_release_url_path "$url"); then
    echo "[casbin-rc1] release URL has no path" >&2
    exit 1
  fi
  base=${path##*/}
  if ! casbin_rc1_version_token_eq "$path" "$version"; then
    echo "[casbin-rc1] release URL does not carry ${version}" >&2
    exit 1
  fi
  if ! casbin_rc1_token_in "$base" "$candidate"; then
    echo "[casbin-rc1] release URL does not carry ${candidate}" >&2
    exit 1
  fi
  path=$(casbin_rc1_artifacts_path)
  file="${path}/.discovered-src-artifacts"
  casbin_rc1_load_manifest "$file"
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    casbin_rc1_artifact_name_ok "$line"
    if ! casbin_rc1_version_token_eq "$line" "$version"; then
      echo "[casbin-rc1] source name does not carry ${version}: ${line}" >&2
      exit 1
    fi
    count=$((count + 1))
  done <<< "$casbin_rc1_manifest_body"
  if [[ "$count" -lt 1 ]]; then
    echo "[casbin-rc1] discovery manifests list no source artifacts" >&2
    exit 1
  fi
}

# The sidecar's first field is a SHA-512 digest. Empty reads, a missing
# sha512sum, a short digest, and a mismatch all fail.
casbin_rc1_verify_archive_sha512() {
  local archive=$1 sidecar text expected actual
  if ! command -v sha512sum >/dev/null 2>&1; then
    echo "[casbin-rc1] sha512sum is missing" >&2
    exit 1
  fi
  sidecar="${archive}.sha512"
  casbin_rc1_regular_file "$archive"
  casbin_rc1_regular_file "$sidecar"
  if ! text=$(cat -- "$sidecar"); then
    echo "[casbin-rc1] cannot read ${sidecar}" >&2
    exit 1
  fi
  text=${text%%$'\n'*}
  expected=${text%%[[:space:]]*}
  if [[ ! "$expected" =~ ^[0-9A-Fa-f]{128}$ ]]; then
    echo "[casbin-rc1] checksum sidecar is not a SHA-512 digest: ${sidecar}" >&2
    exit 1
  fi
  if ! actual=$(sha512sum -- "$archive"); then
    echo "[casbin-rc1] sha512sum failed: ${archive}" >&2
    exit 1
  fi
  actual=${actual%%[[:space:]]*}
  if [[ ! "$actual" =~ ^[0-9A-Fa-f]{128}$ ]]; then
    echo "[casbin-rc1] sha512sum did not return a SHA-512 digest: ${archive}" >&2
    exit 1
  fi
  if [[ "${actual,,}" != "${expected,,}" ]]; then
    echo "[casbin-rc1] SHA-512 mismatch: ${archive}" >&2
    exit 1
  fi
}

casbin_rc1_verify_discovered_checksums() {
  local path=$1 base=$2 line
  casbin_rc1_load_manifest "${path}/${base}" || return 1
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    casbin_rc1_artifact_name_ok "$line"
    casbin_rc1_verify_archive_sha512 "${path}/${line}"
  done <<< "$casbin_rc1_manifest_body"
}

# Filename and binary checks use the same artifact directory as the pin
# check. Generic structure validation hardcodes a different directory.
casbin_rc1_validate_release_structure() {
  local path line archive incubator=0
  casbin_rc1_require_release_pins
  path=$(casbin_rc1_artifacts_path)
  if [[ "${RELEASE_URL:-}" == *"/incubator/"* || "${RELEASE_VERSION:-}" == *incubating* ]]; then
    incubator=1
  fi
  casbin_rc1_load_manifest "${path}/.discovered-src-artifacts"
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    casbin_rc1_artifact_name_ok "$line"
    case "$line" in
      *-src.*|*-source.*) ;;
      *)
        echo "[casbin-rc1] not a source artifact name: ${line}" >&2
        exit 1
        ;;
    esac
    if [[ "$incubator" -eq 1 && "$line" != *incubating* ]]; then
      echo "[casbin-rc1] incubating source artifact must contain incubating: ${line}" >&2
      exit 1
    fi
    archive="${path}/${line}"
    casbin_rc1_regular_file "$archive"
    casbin_rc1_regular_file "${archive}.asc"
    casbin_rc1_verify_archive_sha512 "$archive"
  done <<< "$casbin_rc1_manifest_body"
  casbin_rc1_load_manifest "${path}/.discovered-bin-artifacts"
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    [[ -z "$line" ]] && continue
    echo "[casbin-rc1] unexpected binary artifact: ${line}" >&2
    exit 1
  done <<< "$casbin_rc1_manifest_body"
}

casbin_rc1_fetch() {
  local url=$1 dest=$2 algo=$3 want=$4
  casbin_rc1_need curl
  case "$algo" in
    sha256) casbin_rc1_need sha256sum ;;
    sha512) casbin_rc1_need sha512sum ;;
  esac
  mkdir -p "$(dirname "$dest")"
  if [[ -f "$dest" ]] && casbin_rc1_verify "$dest" "$algo" "$want"; then
    return 0
  fi
  rm -f "$dest" "${dest}.partial"
  curl -fsSL -A 'release-vote-review/1.0' -o "${dest}.partial" "$url"
  mv "${dest}.partial" "$dest"
  casbin_rc1_verify "$dest" "$algo" "$want" || exit 1
}

CASBIN_RC1_ROOT="${HOME}/toolchains"

# Quiet check: path is a regular file under prefix, and its bytes match one
# member of a digest-verified archive. need_exec 1 also requires +x.
casbin_rc1_pinned_file() {
  local path=$1 prefix=$2 archive=$3 member=$4 need_exec=${5:-1}
  local resolved got want got_hex want_hex
  [[ -e "$path" && -d "$prefix" && -f "$archive" ]] || return 1
  prefix=$(cd "$prefix" && pwd -P) || return 1
  resolved=$(readlink -f "$path") || return 1
  case "$resolved" in
    "$prefix"/*) ;;
    *) return 1 ;;
  esac
  [[ -f "$resolved" && -s "$resolved" ]] || return 1
  if [[ "$need_exec" -eq 1 && ! -x "$resolved" ]]; then
    return 1
  fi
  # Both hashes are stdin records, "hex  -". A filename record is a
  # different input. Strip nothing until that record matches.
  got=$(sha256sum < "$resolved") || return 1
  want=$(set -o pipefail; tar -xOf "$archive" "$member" | sha256sum) || return 1
  case "$got" in
    *$'\n'*|*$'\r'*) return 1 ;;
  esac
  case "$want" in
    *$'\n'*|*$'\r'*) return 1 ;;
  esac
  got_hex=${got%%[[:space:]]*}
  want_hex=${want%%[[:space:]]*}
  [[ "$got" == "${got_hex}  -" ]] || return 1
  [[ "$want" == "${want_hex}  -" ]] || return 1
  [[ "$got_hex" =~ ^[0-9a-f]{64}$ && "$got_hex" == "$want_hex" ]]
}

casbin_rc1_tar_member() {
  local archive=$1 pattern=$2 member
  # Read the listing to EOF. Leaving awk at the first match delivers
  # SIGPIPE to tar, and pipefail then reports a member that was found.
  if ! member=$(
    set -o pipefail
    tar -tzf "$archive" | awk -v p="$pattern" '
      $0 ~ p && hit == 0 { seen = $0; hit = 1 }
      END { if (hit == 0) exit 1; print seen }
    '
  ); then
    return 1
  fi
  [[ -n "$member" ]] || return 1
  printf '%s\n' "$member"
}

# Install from the digest-verified archive on every call. A matching
# launcher byte is not the rest of the distribution.
casbin_rc1_java17() {
  local archive member ver top staged prefix
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_need tar
  mkdir -p "${CASBIN_RC1_ROOT}/src"
  archive="${CASBIN_RC1_ROOT}/src/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz"
  casbin_rc1_fetch \
    "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz" \
    "$archive" sha256 \
    "0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4"
  member=$(casbin_rc1_tar_member "$archive" '(^|/)bin/java$') || {
    echo "[casbin-rc1] Temurin archive has no bin/java" >&2
    exit 1
  }
  staged=$(mktemp -d "${CASBIN_RC1_ROOT}/jdk-17.extract.XXXXXX")
  tar -xzf "$archive" -C "$staged"
  top=$(find "$staged" -type f -path '*/bin/java' -print -quit)
  if [[ -z "$top" ]]; then
    rm -rf "$staged"
    echo "[casbin-rc1] Temurin archive has no bin/java" >&2
    exit 1
  fi
  prefix=$(dirname "$(dirname "$top")")
  if ! casbin_rc1_pinned_file "$prefix/bin/java" "$prefix" "$archive" "$member" 1; then
    rm -rf "$staged"
    echo "[casbin-rc1] Temurin java is not the pinned archive" >&2
    exit 1
  fi
  if [[ "$prefix" == "$staged" ]]; then
    casbin_rc1_publish_tree "${CASBIN_RC1_ROOT}" "jdk-17" "$staged"
  else
    casbin_rc1_publish_tree "${CASBIN_RC1_ROOT}" "jdk-17" "$prefix" || {
      rm -rf "$staged"
      exit 1
    }
    rm -rf "$staged"
  fi
  JAVA17="${CASBIN_RC1_ROOT}/jdk-17/bin/java"
  if ! casbin_rc1_pinned_file "$JAVA17" "${CASBIN_RC1_ROOT}/jdk-17" "$archive" "$member" 1; then
    echo "[casbin-rc1] Temurin java is not the pinned archive" >&2
    exit 1
  fi
  export JAVA_HOME="${CASBIN_RC1_ROOT}/jdk-17"
  export PATH="${JAVA_HOME}/bin:${PATH}"
  ver=$("$JAVA17" -version 2>&1) || {
    echo "[casbin-rc1] Temurin java did not run" >&2
    exit 1
  }
  case "$ver" in
    *17.0.21.1*) ;;
    *)
      echo "[casbin-rc1] Temurin java version is not 17.0.21.1" >&2
      exit 1
      ;;
  esac
}

casbin_rc1_maven() {
  local archive member ver staged home
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_java17
  casbin_rc1_need tar
  mkdir -p "${CASBIN_RC1_ROOT}/src"
  archive="${CASBIN_RC1_ROOT}/src/apache-maven-3.9.16-bin.tar.gz"
  casbin_rc1_fetch \
    "https://archive.apache.org/dist/maven/maven-3/3.9.16/binaries/apache-maven-3.9.16-bin.tar.gz" \
    "$archive" sha512 \
    "831a8591fe20c8243b1dbe7d71e3244f31d1665b0804b2e825e38cbbe5ce0cafb8338851f90780735568773e0a6cd07bbec107cda0b896b008b861075358b6f6"
  member=$(casbin_rc1_tar_member "$archive" '(^|/)bin/mvn$') || {
    echo "[casbin-rc1] Maven archive has no bin/mvn" >&2
    exit 1
  }
  staged=$(mktemp -d "${CASBIN_RC1_ROOT}/maven.extract.XXXXXX")
  tar -xzf "$archive" -C "$staged"
  home="${staged}/apache-maven-3.9.16"
  if ! casbin_rc1_pinned_file "${home}/bin/mvn" "$home" "$archive" "$member" 1; then
    rm -rf "$staged"
    echo "[casbin-rc1] Maven archive has no bin/mvn" >&2
    exit 1
  fi
  casbin_rc1_publish_tree "${CASBIN_RC1_ROOT}" "maven" "$home" || {
    rm -rf "$staged"
    exit 1
  }
  rm -rf "$staged"
  MVN="${CASBIN_RC1_ROOT}/maven/bin/mvn"
  if ! casbin_rc1_pinned_file "$MVN" "${CASBIN_RC1_ROOT}/maven" "$archive" "$member" 1; then
    echo "[casbin-rc1] Maven is not the pinned archive" >&2
    exit 1
  fi
  export JAVA_HOME="${CASBIN_RC1_ROOT}/jdk-17"
  export PATH="${JAVA_HOME}/bin:${PATH}"
  ver=$(JAVA_HOME="$JAVA_HOME" PATH="${JAVA_HOME}/bin:${PATH}" "$MVN" -version 2>&1) || {
    echo "[casbin-rc1] Maven did not run" >&2
    exit 1
  }
  case "$ver" in
    *"Apache Maven 3.9.16"*) ;;
    *)
      echo "[casbin-rc1] Maven version is not 3.9.16" >&2
      exit 1
      ;;
  esac
}

casbin_rc1_rat_jar() {
  local archive member jar staged published
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_java17
  casbin_rc1_need tar
  mkdir -p "${CASBIN_RC1_ROOT}/src"
  archive="${CASBIN_RC1_ROOT}/src/apache-rat-0.18-bin.tar.gz"
  casbin_rc1_fetch \
    "https://archive.apache.org/dist/creadur/apache-rat-0.18/apache-rat-0.18-bin.tar.gz" \
    "$archive" sha512 \
    "315b16536526838237c42b5e6b613d29adc77e25a6e44a866b2b7f8b162e03d3629d49c9faea86ceb864a36b2c42838b8ce43d6f2db544e961f2259e242748f4"
  member=$(casbin_rc1_tar_member "$archive" '(^|/)apache-rat-0.18.jar$') || {
    echo "[casbin-rc1] RAT archive has no apache-rat-0.18.jar" >&2
    exit 1
  }
  staged=$(mktemp -d "${CASBIN_RC1_ROOT}/rat.extract.XXXXXX")
  tar -xzf "$archive" -C "$staged"
  jar=$(find "$staged" -type f -name 'apache-rat-0.18.jar' -print -quit)
  if [[ -z "$jar" ]]; then
    rm -rf "$staged"
    echo "[casbin-rc1] RAT archive has no apache-rat-0.18.jar" >&2
    exit 1
  fi
  if ! casbin_rc1_pinned_file "$jar" "$(dirname "$jar")" "$archive" "$member" 0; then
    rm -rf "$staged"
    echo "[casbin-rc1] RAT jar is not the pinned archive" >&2
    exit 1
  fi
  published="${staged}.jar"
  cp -P "$jar" "$published" || {
    rm -rf "$staged" "$published"
    exit 1
  }
  rm -rf "$staged"
  casbin_rc1_publish_file "${CASBIN_RC1_ROOT}" "rat" "apache-rat-0.18.jar" "$published"
  RAT_JAR="${CASBIN_RC1_ROOT}/rat/apache-rat-0.18.jar"
  if ! casbin_rc1_pinned_file "$RAT_JAR" "${CASBIN_RC1_ROOT}/rat" "$archive" "$member" 0; then
    echo "[casbin-rc1] RAT jar is not the pinned archive" >&2
    exit 1
  fi
}

# Resolve bin/python3 under the install prefix before executing it.
# A cache hit that points outside the prefix is not Python 3.12 from this install.
casbin_rc1_python_prefix_ok() {
  local py prefix resolved root install
  [[ -d "${CASBIN_RC1_ROOT}" ]] || return 1
  root=$(cd "${CASBIN_RC1_ROOT}" && pwd -P) || return 1
  install="${root}/python-3.12"
  # A directory symlink is not this install. Do not resolve it and do not
  # run the interpreter that lives on the other side.
  if [[ -L "$install" ]]; then
    return 1
  fi
  [[ -d "$install" ]] || return 1
  prefix=$(cd "$install" && pwd -P) || return 1
  if [[ "$prefix" != "$install" ]]; then
    return 1
  fi
  py="${install}/bin/python3"
  [[ -e "$py" ]] || return 1
  resolved=$(readlink -f "$py") || return 1
  case "$resolved" in
    "$prefix"/*) ;;
    *) return 1 ;;
  esac
  [[ -f "$resolved" && -x "$resolved" ]] || return 1
  PYTHON=$py
  "$resolved" -c 'import sys; raise SystemExit(0 if sys.version_info[:2] == (3, 12) else 1)'
}

casbin_rc1_python() {
  local archive top prefix resolved
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_need tar
  PYTHON="${CASBIN_RC1_ROOT}/python-3.12/bin/python3"
  if casbin_rc1_python_prefix_ok; then
    return 0
  fi
  mkdir -p "${CASBIN_RC1_ROOT}/src"
  archive="${CASBIN_RC1_ROOT}/src/cpython-3.12.16+20261211-x86_64-unknown-linux-gnu-install_only.tar.gz"
  casbin_rc1_fetch \
    "https://github.com/astral-sh/python-build-standalone/releases/download/20261211/cpython-3.12.16%2B20261211-x86_64-unknown-linux-gnu-install_only.tar.gz" \
    "$archive" sha256 \
    "cd959f38722c05b785b263c2514ef9fae32ee0f216de415986e673d6af73dda7"
  rm -rf "${CASBIN_RC1_ROOT}/python-3.12.tmp"
  mkdir -p "${CASBIN_RC1_ROOT}/python-3.12.tmp"
  tar -xzf "$archive" -C "${CASBIN_RC1_ROOT}/python-3.12.tmp"
  # bin/python3 in this archive is a symlink. -type f skips it.
  top=$(find "${CASBIN_RC1_ROOT}/python-3.12.tmp" \( -type f -o -type l \) -path '*/bin/python3' -print -quit)
  if [[ -z "$top" ]]; then
    echo "[casbin-rc1] Python archive has no bin/python3" >&2
    exit 1
  fi
  prefix=$(dirname "$(dirname "$top")")
  prefix=$(cd "$prefix" && pwd -P)
  resolved=$(readlink -f "$top") || {
    echo "[casbin-rc1] Python bin/python3 does not resolve" >&2
    exit 1
  }
  case "$resolved" in
    "$prefix"/*) ;;
    *)
      echo "[casbin-rc1] Python bin/python3 resolves outside the install tree" >&2
      exit 1
      ;;
  esac
  if [[ ! -f "$resolved" || ! -x "$top" ]]; then
    echo "[casbin-rc1] Python bin/python3 is not an executable file" >&2
    exit 1
  fi
  casbin_rc1_publish_tree "${CASBIN_RC1_ROOT}" "python-3.12" "$prefix" || {
    rm -rf "${CASBIN_RC1_ROOT}/python-3.12.tmp"
    exit 1
  }
  rm -rf "${CASBIN_RC1_ROOT}/python-3.12.tmp"
  if ! casbin_rc1_python_prefix_ok; then
    echo "[casbin-rc1] Python 3.12 is not executable after install" >&2
    exit 1
  fi
}

casbin_rc1_rust() {
  local init
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_need curl
  export RUSTUP_HOME="${CASBIN_RC1_ROOT}/rustup"
  export CARGO_HOME="${CASBIN_RC1_ROOT}/cargo"
  if [[ -x "${CARGO_HOME}/bin/cargo" && -x "${CARGO_HOME}/bin/rustc" ]]; then
    export PATH="${CARGO_HOME}/bin:${PATH}"
    return 0
  fi
  mkdir -p "${CASBIN_RC1_ROOT}/src"
  init="${CASBIN_RC1_ROOT}/src/rustup-init"
  casbin_rc1_fetch \
    "https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init" \
    "$init" sha256 \
    "b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55"
  chmod 0755 "$init"
  "$init" -y --no-modify-path --profile minimal --default-toolchain stable
  export PATH="${CARGO_HOME}/bin:${PATH}"
  if [[ ! -x "${CARGO_HOME}/bin/cargo" ]]; then
    echo "[casbin-rc1] rustup did not install cargo" >&2
    exit 1
  fi
}

# The cached binary must resolve inside the prefix and report the pin.
# A symlink to another install does not pass.
casbin_rc1_cached_tool_ok() {
  local path=$1 prefix=$2 version=$3 flag=$4 resolved line
  if [[ -L "$prefix" || ! -d "$prefix" ]]; then
    return 1
  fi
  prefix=$(cd "$prefix" && pwd -P) || return 1
  [[ -e "$path" ]] || return 1
  resolved=$(readlink -f "$path") || return 1
  case "$resolved" in
    "$prefix"/*) ;;
    *) return 1 ;;
  esac
  if [[ -L "$resolved" || ! -f "$resolved" || ! -x "$resolved" ]]; then
    return 1
  fi
  if [[ "$flag" == -v ]]; then
    line=$("$resolved" -v 2>&1) || return 1
  else
    line=$("$resolved" --version 2>&1) || return 1
  fi
  casbin_rc1_version_token_eq "$line" "$version"
}

casbin_rc1_lua_bin_ok() {
  casbin_rc1_cached_tool_ok "${1}/bin/lua" "$1" "5.4.9" -v
}

casbin_rc1_luarocks_bin_ok() {
  casbin_rc1_cached_tool_ok "${1}/bin/luarocks" "$1" "3.12.2" --version
}

# Publish a staged Lua tree only after lua resolves inside it.
# LuaRocks is installed afterwards, configured for this final prefix.
# Removal goes through reset_child, which unlinks a symlink and does
# not follow it.
casbin_rc1_lua_publish_staged() {
  local root=$1 staged=$2 prefix
  if ! casbin_rc1_lua_bin_ok "$staged"; then
    echo "[casbin-rc1] staged Lua is not the pinned install" >&2
    return 1
  fi
  casbin_rc1_publish_tree "$root" "lua-5.4.9" "$staged" || return 1
  root=$(cd "$root" && pwd -P) || return 1
  prefix="${root}/lua-5.4.9"
  if ! casbin_rc1_lua_bin_ok "$prefix"; then
    echo "[casbin-rc1] Lua 5.4.9 is not the pinned install" >&2
    return 1
  fi
}

# CASBIN_RC1_ROOT is the toolchain directory. Create it when it is
# missing. A symlink at that path fails and is not followed. The
# printed path is the canonical directory. Source and staging
# directories are created under that path.
casbin_rc1_toolchain_root() {
  local named root again
  named="${CASBIN_RC1_ROOT:-}"
  if [[ -z "$named" ]]; then
    echo "[casbin-rc1] toolchain root is empty" >&2
    return 1
  fi
  if [[ -L "$named" ]]; then
    echo "[casbin-rc1] toolchain root is a symlink" >&2
    return 1
  fi
  if [[ ! -d "$named" ]]; then
    mkdir -p -- "$named" || return 1
  fi
  if [[ -L "$named" || ! -d "$named" ]]; then
    echo "[casbin-rc1] toolchain root is not a directory" >&2
    return 1
  fi
  root=$(cd -- "$named" && pwd -P) || return 1
  if [[ -L "$root" || ! -d "$root" ]]; then
    echo "[casbin-rc1] toolchain root is not a directory" >&2
    return 1
  fi
  again=$(cd -- "$root" && pwd -P) || return 1
  if [[ "$again" != "$root" ]]; then
    echo "[casbin-rc1] toolchain root canonical path changed" >&2
    return 1
  fi
  printf '%s\n' "$root"
}

# Bind CASBIN_RC1_ROOT to that canonical directory. A symlink fails
# and is not followed. Cache probes, downloads, and publication run
# only after this returns.
casbin_rc1_use_toolchain_root() {
  local root
  root=$(casbin_rc1_toolchain_root) || return 1
  CASBIN_RC1_ROOT=$root
  export CASBIN_RC1_ROOT
}

# cd, configure, make, and make install each have to succeed. This
# function is invoked as the left side of ||, which turns errexit off,
# so the steps are chained. The cd stays in a subshell.
casbin_rc1_luarocks_build() {
  local src=$1 prefix=$2
  (
    cd "${src}/luarocks-3.12.2" &&
      ./configure --prefix="$prefix" --lua-version=5.4 \
        --with-lua-bin="${prefix}/bin" --with-lua-include="${prefix}/include" &&
      make &&
      make install
  )
}

casbin_rc1_lua() {
  local prefix root stage src cc rock pcre2_ok
  casbin_rc1_use_toolchain_root || exit 1
  prefix="${CASBIN_RC1_ROOT}/lua-5.4.9"
  casbin_rc1_need tar make curl
  if command -v cc >/dev/null 2>&1; then
    cc=cc
  elif command -v gcc >/dev/null 2>&1; then
    cc=gcc
  else
    casbin_rc1_stop_dnf "missing cc and gcc, needed to build Lua 5.4.9"
  fi
  pcre2_ok=0
  if [[ -f /usr/include/pcre2.h || -f /usr/include/pcre2/pcre2.h ]]; then
    pcre2_ok=1
  elif command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libpcre2-8; then
    pcre2_ok=1
  fi
  if [[ "$pcre2_ok" -eq 0 ]]; then
    casbin_rc1_stop_dnf "libpcre2 headers are missing, needed to build lrexlib-pcre2 for the Lua tests"
  fi
  if ! casbin_rc1_lua_bin_ok "$prefix" || ! casbin_rc1_luarocks_bin_ok "$prefix"; then
    root=$(casbin_rc1_toolchain_root) || exit 1
    prefix="${root}/lua-5.4.9"
    if [[ -L "${root}/src" ]]; then
      echo "[casbin-rc1] toolchain src is a symlink" >&2
      exit 1
    fi
    mkdir -p -- "${root}/src" || exit 1
    src=$(cd "${root}/src" && pwd -P) || exit 1
    if [[ "$src" != "${root}/src" ]]; then
      echo "[casbin-rc1] toolchain src escapes the toolchain root" >&2
      exit 1
    fi
    # Digests are checked before the live prefix is replaced.
    casbin_rc1_fetch "https://www.lua.org/ftp/lua-5.4.9.tar.gz" \
      "${src}/lua-5.4.9.tar.gz" sha256 \
      "2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6"
    casbin_rc1_fetch "https://luarocks.org/releases/luarocks-3.12.2.tar.gz" \
      "${src}/luarocks-3.12.2.tar.gz" sha256 \
      "b0e0c85205841ddd7be485f53d6125766d18a81d226588d2366931e9a1484492"
    casbin_rc1_reset_child "$root" "lua-5.4.9-stage" || exit 1
    mkdir -p -- "${root}/lua-5.4.9-stage" || exit 1
    stage=$(cd "${root}/lua-5.4.9-stage" && pwd -P) || exit 1
    if [[ -L "${root}/lua-5.4.9-stage" || "$stage" != "${root}/lua-5.4.9-stage" ]]; then
      echo "[casbin-rc1] Lua staging directory is not owned" >&2
      exit 1
    fi
    casbin_rc1_reset_child "$src" "lua-5.4.9" || exit 1
    tar -xzf "${src}/lua-5.4.9.tar.gz" -C "$src"
    make -C "${src}/lua-5.4.9" linux CC="$cc"
    make -C "${src}/lua-5.4.9" install INSTALL_TOP="$stage"
    casbin_rc1_reset_child "$src" "lua-5.4.9" || exit 1
    casbin_rc1_lua_publish_staged "$root" "$stage" || exit 1
    prefix="${root}/lua-5.4.9"
    # The launcher records the configure prefix. Configure for the
    # published directory, not the stage that was just renamed away.
    casbin_rc1_reset_child "$src" "luarocks-3.12.2" || exit 1
    tar -xzf "${src}/luarocks-3.12.2.tar.gz" -C "$src"
    casbin_rc1_luarocks_build "$src" "$prefix" || exit 1
    casbin_rc1_reset_child "$src" "luarocks-3.12.2" || exit 1
    if ! casbin_rc1_luarocks_bin_ok "$prefix"; then
      echo "[casbin-rc1] LuaRocks 3.12.2 is not the pinned install" >&2
      exit 1
    fi
  fi
  export PATH="${prefix}/bin:${PATH}"
  # luacheck and busted are the claimed commands. busted-htest is the
  # -o htest reporter. lualogging, luaposix, and lrexlib-pcre2 are
  # requires in this tree. Coverage rocks are not installed.
  # Versions are unpinned, same as CI.
  for rock in lualogging busted busted-htest luacheck luaposix lrexlib-pcre2; do
    if ! luarocks show "$rock" >/dev/null 2>&1; then
      luarocks install "$rock"
    fi
  done
}

# configure --prefix and make install place the runtime at
# $root/lib/erlang. The full version is
# releases/<otp_release>/OTP_VERSION under that root.
# otp_release for 26.2.5.9 is 26. $root/releases/OTP_VERSION is not
# the installed file.
casbin_rc1_otp_version_ok() {
  local root=$1 want=26.2.5.9 rel runtime verfile ver resolved tool prefix
  rel=${want%%.*}
  # The prefix must be the real otp-26.2.5.9 child of the toolchain
  # root. A symlink there is a different installation.
  [[ -d "${CASBIN_RC1_ROOT:-}" ]] || return 1
  tool=$(cd "${CASBIN_RC1_ROOT}" && pwd -P) || return 1
  prefix="${tool}/otp-26.2.5.9"
  if [[ -L "$prefix" || ! -d "$prefix" ]]; then
    return 1
  fi
  resolved=$(cd "$prefix" && pwd -P) || return 1
  if [[ "$resolved" != "$prefix" ]]; then
    return 1
  fi
  if [[ -L "$root" || ! -d "$root" ]]; then
    return 1
  fi
  root=$(cd "$root" && pwd -P) || return 1
  if [[ "$root" != "$prefix" ]]; then
    return 1
  fi
  runtime="${root}/lib/erlang"
  if [[ -L "$runtime" || ! -d "$runtime" ]]; then
    return 1
  fi
  resolved=$(cd "$runtime" && pwd -P) || return 1
  if [[ "$resolved" != "$runtime" ]]; then
    return 1
  fi
  verfile="${runtime}/releases/${rel}/OTP_VERSION"
  if [[ -L "$verfile" || ! -f "$verfile" ]]; then
    return 1
  fi
  resolved=$(cd "$(dirname "$verfile")" && pwd -P) || return 1
  if [[ "$resolved" != "${runtime}/releases/${rel}" ]]; then
    return 1
  fi
  if ! ver=$(cat -- "$verfile"); then
    return 1
  fi
  ver=${ver//$'\r'/}
  ver="${ver#"${ver%%[![:space:]]*}"}"
  ver="${ver%"${ver##*[![:space:]]}"}"
  [[ "$ver" == "$want" ]]
}

# OTP installs $prefix/bin/erl as a symlink to the launcher under
# $prefix/lib/erlang. Follow it. The final target must be a regular
# executable inside the runtime whose OTP_VERSION was checked.
casbin_rc1_otp_launcher() {
  local root=$1 runtime launcher target
  casbin_rc1_otp_version_ok "$root" || return 1
  root=$(cd "$root" && pwd -P) || return 1
  runtime="${root}/lib/erlang"
  launcher="${root}/bin/erl"
  if [[ ! -e "$launcher" || ! -x "$launcher" ]]; then
    return 1
  fi
  target=$(readlink -f "$launcher") || return 1
  if [[ -L "$target" || ! -f "$target" || ! -x "$target" ]]; then
    return 1
  fi
  case "$target" in
    "$runtime"/*) ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$target"
}

# PATH may list Elixir's bin before the OTP launcher. The erl that
# command lookup finds must be the verified launcher, or Mix would
# run a different VM than the crypto check.
casbin_rc1_otp_path_ok() {
  local launcher=$1 selected
  selected=$(command -v erl) || return 1
  selected=$(readlink -f "$selected") || return 1
  [[ "$selected" == "$launcher" ]]
}

# The VM that the resolved launcher starts must report this runtime.
# code:root_dir() has to be this prefix's lib/erlang.
casbin_rc1_otp_runtime_ok() {
  local root=$1 runtime launcher got resolved
  launcher=$(casbin_rc1_otp_launcher "$root") || return 1
  root=$(cd "$root" && pwd -P) || return 1
  runtime="${root}/lib/erlang"
  if ! got=$("$launcher" -noshell -eval 'io:format("~s",[code:root_dir()]), halt(0).'); then
    return 1
  fi
  got=${got//$'\r'/}
  got="${got#"${got%%[![:space:]]*}"}"
  got="${got%"${got##*[![:space:]]}"}"
  [[ -n "$got" && -d "$got" && ! -L "$got" ]] || return 1
  resolved=$(cd "$got" && pwd -P) || return 1
  [[ "$resolved" == "$runtime" ]]
}

casbin_rc1_elixir_short_ok() {
  local bin=$1 line
  [[ -x "$bin" ]] || return 1
  if ! line=$("$bin" --short-version); then
    return 1
  fi
  line=${line//$'\r'/}
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  [[ "$line" == "1.15.8" ]]
}

# Both launchers must resolve to regular executables inside the prefix
# before either one runs. An out-of-prefix link is a failed cache.
casbin_rc1_elixir_resolved() {
  local elixir=$1 name=$2 root resolved
  if [[ -L "$elixir" || ! -d "$elixir" ]]; then
    return 1
  fi
  root=$(cd "$elixir" && pwd -P) || return 1
  [[ -e "${elixir}/bin/${name}" ]] || return 1
  resolved=$(readlink -f "${elixir}/bin/${name}") || return 1
  case "$resolved" in
    "$root"/*) ;;
    *) return 1 ;;
  esac
  if [[ -L "$resolved" || ! -f "$resolved" || ! -x "$resolved" ]]; then
    return 1
  fi
  printf '%s\n' "$resolved"
}

casbin_rc1_elixir_cache_ok() {
  local elixir=$1 elixir_bin mix_bin
  elixir_bin=$(casbin_rc1_elixir_resolved "$elixir" elixir) || return 1
  mix_bin=$(casbin_rc1_elixir_resolved "$elixir" mix) || return 1
  casbin_rc1_elixir_short_ok "$elixir_bin"
}

# Elixir execs the command name erl. Point that name at the verified
# launcher so a cached erl in the Elixir prefix is not the one Mix runs.
casbin_rc1_pin_otp_launcher() {
  local launcher=$1 elixir=$2 otp=$3 erl_dir root
  root="${CASBIN_RC1_ROOT:-}"
  if [[ -z "$root" || -L "$root" || ! -d "$root" ]]; then
    return 1
  fi
  root=$(cd "$root" && pwd -P) || return 1
  erl_dir="${root}/otp-erl"
  rm -rf -- "$erl_dir"
  mkdir -p -- "$erl_dir"
  ln -s "$launcher" "${erl_dir}/erl"
  export PATH="${erl_dir}:${elixir}/bin:${otp}/bin:${PATH}"
}

# Prints nothing and returns 0 when this OTP's crypto NIF links OpenSSL 3
# and the ssl application starts. A prebuilt that needs libcrypto.so.1.1 fails.
casbin_rc1_otp_crypto_ok() {
  local root=$1 lib launcher
  launcher=$(casbin_rc1_otp_launcher "$root") || return 1
  lib=$("$launcher" -noshell -eval 'case crypto:info_lib() of [{_,_,V}|_] -> io:format("~s",[V]); _ -> io:format("missing") end, halt(0).') || return 1
  case "$lib" in
    "OpenSSL 3"*) ;;
    *)
      echo "[casbin-rc1] OTP crypto is ${lib}, need OpenSSL 3" >&2
      return 1
      ;;
  esac
  "$launcher" -noshell -eval 'case application:ensure_all_started(ssl) of {ok,_} -> halt(0); _ -> halt(1) end.' || return 1
}

casbin_rc1_elixir() {
  local otp elixir jobs src launcher launcher_bin otp_root elixir_bin
  casbin_rc1_use_toolchain_root || exit 1
  casbin_rc1_need tar unzip
  otp="${CASBIN_RC1_ROOT}/otp-26.2.5.9"
  elixir="${CASBIN_RC1_ROOT}/elixir-1.15.8"
  # The hex.pm Ubuntu 20.04 prebuilt has no bin/erl until Install, and its
  # crypto NIF needs libcrypto.so.1.1. Build the same OTP version from the
  # upstream source so it links the image OpenSSL.
  if [[ ! -x "${otp}/bin/erl" ]] || ! casbin_rc1_otp_runtime_ok "$otp" || ! casbin_rc1_otp_crypto_ok "$otp"; then
    if ! command -v cc >/dev/null 2>&1 && ! command -v gcc >/dev/null 2>&1; then
      casbin_rc1_stop_dnf "missing cc and gcc, needed to build OTP 26.2.5.9"
    fi
    if [[ ! -f /usr/include/openssl/ssl.h ]]; then
      casbin_rc1_stop_dnf "OpenSSL headers are missing, needed to build OTP 26.2.5.9 against the image OpenSSL"
    fi
    casbin_rc1_need make perl
    mkdir -p "${CASBIN_RC1_ROOT}/src"
    casbin_rc1_fetch \
      "https://github.com/erlang/otp/releases/download/OTP-26.2.5.9/otp_src_26.2.5.9.tar.gz" \
      "${CASBIN_RC1_ROOT}/src/otp_src_26.2.5.9.tar.gz" sha256 \
      "fb626d82c6a4fb7a85db8f8f12c8689ad669791d58982f91b05d226785b56175"
    rm -rf "$otp" "${CASBIN_RC1_ROOT}/src/otp_src_26.2.5.9"
    tar -xzf "${CASBIN_RC1_ROOT}/src/otp_src_26.2.5.9.tar.gz" -C "${CASBIN_RC1_ROOT}/src"
    src="${CASBIN_RC1_ROOT}/src/otp_src_26.2.5.9"
    if [[ ! -x "${src}/configure" ]]; then
      echo "[casbin-rc1] OTP source archive has no configure" >&2
      exit 1
    fi
    jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
    case "$jobs" in
      ''|*[!0-9]*) jobs=1 ;;
    esac
    # assemble exports INSTALL_PREFIX. OTP 26 uses that value as DESTDIR
    # when DESTDIR is unset, which stages the install outside --prefix.
    (
      unset INSTALL_PREFIX
      unset DESTDIR
      cd "$src"
      ./configure --prefix="$otp"
      make -j"$jobs"
      make install
    )
    rm -rf "$src"
    if [[ ! -x "${otp}/bin/erl" ]]; then
      echo "[casbin-rc1] OTP 26.2.5.9 did not install bin/erl" >&2
      exit 1
    fi
  fi
  if ! casbin_rc1_otp_runtime_ok "$otp"; then
    echo "[casbin-rc1] OTP runtime is not 26.2.5.9 at the install root" >&2
    exit 1
  fi
  if ! casbin_rc1_otp_crypto_ok "$otp"; then
    echo "[casbin-rc1] OTP crypto or TLS check failed" >&2
    exit 1
  fi
  if ! launcher=$(casbin_rc1_otp_launcher "$otp"); then
    echo "[casbin-rc1] OTP runtime is not 26.2.5.9 at the install root" >&2
    exit 1
  fi
  launcher_bin=$(cd "$(dirname "$launcher")" && pwd -P) || exit 1
  otp_root=$(cd "$otp" && pwd -P) || exit 1
  case "$launcher_bin" in
    "${otp_root}/lib/erlang"/*) ;;
    *)
      echo "[casbin-rc1] OTP launcher is outside the install root" >&2
      exit 1
      ;;
  esac
  export PATH="${launcher_bin}:${otp}/bin:${PATH}"
  if ! casbin_rc1_elixir_cache_ok "$elixir"; then
    casbin_rc1_fetch \
      "https://github.com/elixir-lang/elixir/releases/download/v1.15.8/elixir-otp-26.zip" \
      "${CASBIN_RC1_ROOT}/src/elixir-otp-26.zip" sha256 \
      "badde8af3d39232761ce9b2f601d73b2ec65d7f20cedd989b36f726b6562ad69"
    rm -rf "$elixir"
    mkdir -p "$elixir"
    unzip -q "${CASBIN_RC1_ROOT}/src/elixir-otp-26.zip" -d "$elixir"
  fi
  if ! casbin_rc1_elixir_cache_ok "$elixir"; then
    echo "[casbin-rc1] Elixir 1.15.8 cache has no pinned mix" >&2
    exit 1
  fi
  CASBIN_RC1_MIX=$(casbin_rc1_elixir_resolved "$elixir" mix) || exit 1
  elixir_bin=$(casbin_rc1_elixir_resolved "$elixir" elixir) || exit 1
  export CASBIN_RC1_MIX
  # Elixir's script execs the command name erl. The first PATH entry is
  # a link to the verified launcher, ahead of any cached erl.
  casbin_rc1_pin_otp_launcher "$launcher" "$elixir" "$otp" || exit 1
  if ! casbin_rc1_otp_path_ok "$launcher"; then
    echo "[casbin-rc1] PATH erl is not the verified OTP launcher" >&2
    exit 1
  fi
  if ! casbin_rc1_elixir_short_ok "$elixir_bin"; then
    echo "[casbin-rc1] elixir is not 1.15.8" >&2
    exit 1
  fi
}

# The checkout directory for this component and a 40 hex commit.
# The commit is checked before the path is built. The result is one
# direct child of the canonical toolchain root.
casbin_rc1_conformance_dest() {
  local sha=$1 root name
  if [[ ! "$sha" =~ ^[0-9a-f]{40}$ ]]; then
    echo "[casbin-rc1] conformance commit is not 40 hex characters" >&2
    return 1
  fi
  case "${NAME:-}" in
    pycasbin) name="conformance-py-${sha}" ;;
    casbin-rs) name="conformance-rs-${sha}" ;;
    *)
      echo "[casbin-rc1] conformance is not used by ${NAME:-}" >&2
      return 1
      ;;
  esac
  root=$(casbin_rc1_toolchain_root) || return 1
  printf '%s\n' "${root}/${name}"
}

casbin_rc1_conformance() {
  local dest=$1 repo=$2 sha=$3 name root expected origin head status rc
  if [[ ! "$sha" =~ ^[0-9a-f]{40}$ ]]; then
    echo "[casbin-rc1] conformance commit is not 40 hex characters" >&2
    exit 1
  fi
  case "${NAME:-}" in
    pycasbin) name="conformance-py-${sha}" ;;
    casbin-rs) name="conformance-rs-${sha}" ;;
    *)
      echo "[casbin-rc1] conformance is not used by ${NAME:-}" >&2
      exit 1
      ;;
  esac
  root=$(casbin_rc1_toolchain_root) || exit 1
  expected="${root}/${name}"
  if [[ "$dest" != "$expected" ]]; then
    echo "[casbin-rc1] conformance path is not the toolchain child" >&2
    exit 1
  fi
  casbin_rc1_reset_child "$root" "$name" || exit 1
  casbin_rc1_need git
  mkdir -p -- "$expected"
  dest=$expected
  git -C "$dest" init
  git -C "$dest" remote add origin "$repo"
  origin=$(git -C "$dest" remote get-url origin)
  if [[ "$origin" != "$repo" ]]; then
    echo "[casbin-rc1] conformance origin is not ${repo}" >&2
    exit 1
  fi
  git -C "$dest" fetch --depth 1 origin "$sha"
  git -C "$dest" checkout --detach FETCH_HEAD
  head=$(git -C "$dest" rev-parse HEAD)
  if [[ "$head" != "$sha" ]]; then
    echo "[casbin-rc1] conformance HEAD is not ${sha}" >&2
    exit 1
  fi
  set +e
  status=$(git -C "$dest" status --porcelain)
  rc=$?
  set -e
  if [[ "$rc" -ne 0 ]]; then
    echo "[casbin-rc1] conformance status failed" >&2
    exit 1
  fi
  if [[ -n "$status" ]]; then
    echo "[casbin-rc1] conformance tree is not clean" >&2
    exit 1
  fi
}

# The binary count is the one Binaries line in the Counters section.
# The value is an unsigned integer, optionally followed by the RAT
# description "A count of binary files." Another Binaries label on
# that line, a missing line, or two counter lines all fail.
casbin_rc1_rat_binary_counter() {
  local report=$1 line trimmed raw saw=0 value="" state=0
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
    if [[ "$state" -eq 0 && "$trimmed" == "Counters" ]]; then
      state=1
      continue
    fi
    if [[ "$state" -eq 1 ]]; then
      case "$trimmed" in
        -----*) state=2 ;;
        *) state=0 ;;
      esac
      continue
    fi
    if [[ "$state" -ne 2 ]]; then
      continue
    fi
    if [[ -z "$trimmed" || "$trimmed" == -----* || "$trimmed" == \** ]]; then
      state=0
      continue
    fi
    case "$trimmed" in
      "Binaries:"*)
        raw=${trimmed#"Binaries:"}
        raw=${raw#"${raw%%[![:space:]]*}"}
        raw=${raw%"${raw##*[![:space:]]}"}
        # A second label on the same record is not a description.
        # RAT 0.18 writes "94    A count of binary files."
        if [[ "$raw" == *"Binaries:"* ]]; then
          return 1
        fi
        if [[ "$raw" =~ ^(0|[1-9][0-9]{0,8})$ ]]; then
          :
        elif [[ "$raw" =~ ^(0|[1-9][0-9]{0,8})[[:space:]]+A[[:space:]]count[[:space:]]of[[:space:]]binary[[:space:]]files\.$ ]]; then
          :
        else
          return 1
        fi
        if [[ "$saw" -eq 1 ]]; then
          return 1
        fi
        saw=1
        value=${BASH_REMATCH[1]}
        ;;
    esac
  done < "$report"
  if [[ "$saw" -ne 1 ]]; then
    return 1
  fi
  printf '%s\n' "$value"
}

# The unapproved count is the one Unapproved line in the Counters
# section. A leading ! is the RAT overrun mark. A later detail path
# is not a counter. A missing, malformed, or duplicate line fails.
casbin_rc1_rat_unapproved_counter() {
  local report=$1 line trimmed body raw saw=0 value="" state=0
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
    if [[ "$state" -eq 0 && "$trimmed" == "Counters" ]]; then
      state=1
      continue
    fi
    if [[ "$state" -eq 1 ]]; then
      case "$trimmed" in
        -----*) state=2 ;;
        *) state=0 ;;
      esac
      continue
    fi
    if [[ "$state" -ne 2 ]]; then
      continue
    fi
    if [[ -z "$trimmed" || "$trimmed" == -----* || "$trimmed" == \** ]]; then
      state=0
      continue
    fi
    body=$trimmed
    if [[ "$body" == "!"* ]]; then
      body=${body#"!"}
      body=${body#"${body%%[![:space:]]*}"}
    fi
    case "$body" in
      "Unapproved:"*)
        raw=${body#"Unapproved:"}
        raw=${raw#"${raw%%[![:space:]]*}"}
        raw=${raw%"${raw##*[![:space:]]}"}
        if [[ "$raw" == *"Unapproved:"* ]]; then
          return 1
        fi
        if [[ "$raw" =~ ^(0|[1-9][0-9]{0,8})$ ]]; then
          :
        elif [[ "$raw" =~ ^(0|[1-9][0-9]{0,8})[[:space:]]+A[[:space:]]count[[:space:]]of[[:space:]]unapproved[[:space:]]licenses\.$ ]]; then
          :
        else
          return 1
        fi
        if [[ "$saw" -eq 1 ]]; then
          return 1
        fi
        saw=1
        value=${BASH_REMATCH[1]}
        ;;
    esac
  done < "$report"
  if [[ "$saw" -ne 1 ]]; then
    return 1
  fi
  printf '%s\n' "$value"
}

# Split a RAT report into classified paths and unbound B marks.
# A path record is a slash-rooted path with no spaces. A header such
# as Detail is not a path. A B mark binds to one such record or it is
# unbound. A blank line, a summary line, the legend "B Binary file",
# or another classification clears the pending path.
casbin_rc1_rat_split_binaries() {
  local report=$1 path_file=$2 unbound_file=$3
  : > "$path_file"
  : > "$unbound_file"
  awk -v path_out="$path_file" -v unbound_out="$unbound_file" '
    function is_path(s) {
      return s ~ /^\// && s !~ /[[:space:]]/
    }
    {
      line=$0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "") { pending=""; next }
      if (line ~ /^B[[:space:]]+/) {
        rest=line
        sub(/^B[[:space:]]+/, "", rest)
        if (rest == "Binary file") { pending=""; next }
        if (!is_path(pending)) { print rest >> unbound_out; pending=""; next }
        print pending >> path_out
        pending=""
        next
      }
      if (line ~ /^(Notes|Binaries|Archives|Standards|Unapproved|Unknown):/) { pending=""; next }
      if (line ~ /^(S|N|AL|!|\?)[[:space:]]/) { pending=""; next }
      if (is_path(line)) pending=line
      else pending=""
    }
  ' "$report"
}

# One Counters record for Notes, Archives, or Standards. The value is
# an unsigned integer, optionally followed by that label's RAT
# description. A leading ! is the overrun mark. A later detail path
# is not a counter. A second record or a malformed record fails.
# A missing record returns 2. RAT 0.18 emits Archives and Standards.
# It does not emit Notes.
casbin_rc1_rat_section_count() {
  local report=$1 label=$2 line trimmed body raw saw=0 value="" state=0 desc_re
  case "$label" in
    Notes)
      desc_re='^(0|[1-9][0-9]{0,8})[[:space:]]+A[[:space:]]count[[:space:]]of[[:space:]]note[[:space:]]files\.$'
      ;;
    Archives)
      desc_re='^(0|[1-9][0-9]{0,8})[[:space:]]+A[[:space:]]count[[:space:]]of[[:space:]]archive[[:space:]]files\.$'
      ;;
    Standards)
      desc_re='^(0|[1-9][0-9]{0,8})[[:space:]]+A[[:space:]]count[[:space:]]of[[:space:]]standard[[:space:]]files\.$'
      ;;
    *)
      return 1
      ;;
  esac
  while IFS= read -r line || [[ -n "${line:-}" ]]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
    if [[ "$state" -eq 0 && "$trimmed" == "Counters" ]]; then
      state=1
      continue
    fi
    if [[ "$state" -eq 1 ]]; then
      case "$trimmed" in
        -----*) state=2 ;;
        *) state=0 ;;
      esac
      continue
    fi
    if [[ "$state" -ne 2 ]]; then
      continue
    fi
    if [[ -z "$trimmed" || "$trimmed" == -----* || "$trimmed" == \** ]]; then
      state=0
      continue
    fi
    body=$trimmed
    if [[ "$body" == "!"* ]]; then
      body=${body#"!"}
      body=${body#"${body%%[![:space:]]*}"}
    fi
    case "$body" in
      "${label}:"*)
        raw=${body#"${label}:"}
        raw=${raw#"${raw%%[![:space:]]*}"}
        raw=${raw%"${raw##*[![:space:]]}"}
        if [[ "$raw" == *"${label}:"* ]]; then
          return 1
        fi
        if [[ "$raw" =~ ^(0|[1-9][0-9]{0,8})$ ]]; then
          :
        elif [[ "$raw" =~ $desc_re ]]; then
          :
        else
          return 1
        fi
        if [[ "$saw" -eq 1 ]]; then
          return 1
        fi
        saw=1
        value=${BASH_REMATCH[1]}
        ;;
    esac
  done < "$report"
  if [[ "$saw" -ne 1 ]]; then
    return 2
  fi
  printf '%s\n' "$value"
}

# A RAT count is a canonical decimal: 0, or a number that does not start
# with 0, at most nine digits. A leading zero is not zero. The limit
# keeps a later arithmetic sum inside a signed 64-bit value.
casbin_rc1_rat_count_canonical() {
  [[ "$1" =~ ^(0|[1-9][0-9]{0,8})$ ]]
}

casbin_rc1_rat_sum() {
  local notes=$1 binaries=$2 archives=$3 standards=$4
  casbin_rc1_rat_count_canonical "$notes" || return 1
  casbin_rc1_rat_count_canonical "$binaries" || return 1
  casbin_rc1_rat_count_canonical "$archives" || return 1
  casbin_rc1_rat_count_canonical "$standards" || return 1
  echo $((notes + binaries + archives + standards))
}

# Clear only when both values are the canonical zero.
casbin_rc1_rat_header_clear() {
  local unapproved=$1 jar_rc=$2
  casbin_rc1_rat_count_canonical "$unapproved" || return 1
  casbin_rc1_rat_count_canonical "$jar_rc" || return 1
  [[ "$unapproved" == "0" && "$jar_rc" == "0" ]]
}

casbin_rc1_rat_counts_equal() {
  local left=$1 right=$2
  casbin_rc1_rat_count_canonical "$left" || return 1
  casbin_rc1_rat_count_canonical "$right" || return 1
  [[ "$left" == "$right" ]]
}

casbin_rc1_rat_jar_scan() {
  local report out_dir jar_rc=0 line notes=0 binaries=0 archives=0 standards=0 unapproved="" sum binaries_ok=0 notes_rc=0
  local -a pipe=()
  casbin_rc1_one_tree
  casbin_rc1_fresh_tree
  if [[ ! -f "${TREE}/.rat-excludes" ]]; then
    echo "[apache-rat] missing .rat-excludes in the extract" >&2
    exit 1
  fi
  casbin_rc1_rat_jar
  out_dir="${PARTS_DIR:-$HOME/bom-parts}/review-output/${NAME}"
  mkdir -p "$out_dir"
  report="${out_dir}/rat-jar.txt"
  rm -f "$report"
  echo "[apache-rat] java: ${JAVA17}"
  echo "[apache-rat] jar: ${RAT_JAR}"
  echo "[apache-rat] tree: ${TREE}"
  echo "[apache-rat] command: java -jar apache-rat-0.18.jar --scan-hidden-directories --exclude-file .rat-excludes --dir ."
  if [[ ! -d "$TREE" ]]; then
    echo "[apache-rat] extract directory is missing" >&2
    exit 1
  fi
  set +e
  (
    set -e
    cd "$TREE" || {
      echo "[apache-rat] cannot enter ${TREE}" >&2
      exit 1
    }
    "$JAVA17" -jar "$RAT_JAR" --scan-hidden-directories --exclude-file .rat-excludes --dir .
  ) | tee "$report"
  pipe=("${PIPESTATUS[@]}")
  set -e
  jar_rc=${pipe[0]}
  if [[ ${#pipe[@]} -lt 2 || "${pipe[1]}" -ne 0 ]]; then
    echo "[apache-rat] report capture failed" >&2
    exit 1
  fi
  if notes=$(casbin_rc1_rat_section_count "$report" Notes); then
    :
  else
    notes_rc=$?
    if [[ "$notes_rc" -eq 2 ]]; then
      notes=0
    else
      echo "[apache-rat] Notes counter is not one count" >&2
      exit 1
    fi
  fi
  if ! archives=$(casbin_rc1_rat_section_count "$report" Archives); then
    echo "[apache-rat] Archives counter is missing or not one count" >&2
    exit 1
  fi
  if ! standards=$(casbin_rc1_rat_section_count "$report" Standards); then
    echo "[apache-rat] Standards counter is missing or not one count" >&2
    exit 1
  fi
  if ! unapproved=$(casbin_rc1_rat_unapproved_counter "$report"); then
    echo "[apache-rat] Unapproved counter is missing or not one count" >&2
    exit 1
  fi
  if binaries=$(casbin_rc1_rat_binary_counter "$report"); then
    binaries_ok=1
  else
    binaries=0
  fi
  if ! sum=$(casbin_rc1_rat_sum "$notes" "$binaries" "$archives" "$standards"); then
    echo "[apache-rat] counter is not a canonical count" >&2
    exit 1
  fi
  echo "[apache-rat] Notes: ${notes}"
  echo "[apache-rat] Binaries: ${binaries}"
  echo "[apache-rat] Archives: ${archives}"
  echo "[apache-rat] Standards: ${standards}"
  echo "[apache-rat] Unapproved: ${unapproved}"
  echo "[apache-rat] jar exit: ${jar_rc}"
  if [[ "$sum" == "0" ]]; then
    echo "[apache-rat] scanned zero files" >&2
    exit 1
  fi
  local header_exit=0 binary_exit=0 path resolved desc base paths path_count unbound_count
  if casbin_rc1_rat_header_clear "$unapproved" "$jar_rc"; then
    echo "[apache-rat] HEADER_EXIT 0"
  else
    header_exit=1
    echo "[apache-rat] HEADER_EXIT 1"
  fi
  paths="${out_dir}/rat-binary-paths.txt"
  casbin_rc1_rat_split_binaries "$report" "$paths" "${paths}.unbound"
  path_count=$(grep -c . "$paths" || true)
  unbound_count=$(grep -c . "${paths}.unbound" || true)
  if [[ "$binaries_ok" -ne 1 ]]; then
    echo "[apache-rat] binary counter is missing or malformed" >&2
    binary_exit=1
  elif ! casbin_rc1_rat_counts_equal "$path_count" "$binaries"; then
    echo "[apache-rat] binary count ${binaries} does not match classified paths ${path_count}" >&2
    binary_exit=1
  fi
  if ! casbin_rc1_rat_count_canonical "$unbound_count" || [[ "$unbound_count" != "0" ]]; then
    echo "[apache-rat] unbound binary mark" >&2
    binary_exit=1
  fi
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    path=${path#/}
    resolved="${TREE}/${path}"
    base=$(basename "$path" | tr '[:upper:]' '[:lower:]')
    case "$base" in
      *.so|*.so.[0-9]*|*.dylib|*.dylib.[0-9]*|*.dll|*.class|*.jar|*.o|*.a|*.exe|*.pyc|*.whl|*.node)
        echo "[apache-rat] compiled: ${path}"
        binary_exit=1
        continue
        ;;
    esac
    if [[ ! -f "$resolved" ]]; then
      echo "[apache-rat] unresolved binary mark: ${path}"
      binary_exit=1
      continue
    fi
    if ! command -v file >/dev/null 2>&1; then
      echo "[apache-rat] file(1) is missing: ${path}" >&2
      binary_exit=1
      continue
    fi
    if ! desc=$(file -b -- "$resolved"); then
      echo "[apache-rat] file(1) failed: ${path}" >&2
      binary_exit=1
      continue
    fi
    desc=$(printf '%s' "$desc" | tr '[:upper:]' '[:lower:]')
    case "$desc" in
      *cannot\ open*|*no\ such\ file*|*cannot\ read*|'')
        echo "[apache-rat] file(1) diagnostic: ${path}" >&2
        binary_exit=1
        continue
        ;;
    esac
    case "$desc" in
      *elf*|*mach-o*|*pe32*|*ms-dos*|*java?class*|*byte-compiled*|*shared?object*|*ar?archive*)
        echo "[apache-rat] compiled: ${path}"
        binary_exit=1
        ;;
    esac
  done < "$paths"
  if [[ "$binary_exit" -eq 0 ]]; then
    echo "[apache-rat] No compiled binaries in the RAT binary list"
    echo "[apache-rat] BINARY_EXIT 0"
  else
    echo "[apache-rat] BINARY_EXIT 1"
  fi
  if [[ "$header_exit" -ne 0 || "$binary_exit" -ne 0 ]]; then
    exit 1
  fi
}
