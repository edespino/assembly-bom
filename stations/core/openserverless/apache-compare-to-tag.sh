#!/usr/bin/env bash
# Parent-tag compare, then the gitlinks. The signed archive includes the
# submodule trees. The generic step treats those files as unexpected
# because a parent clone does not expand gitlinks. This step accepts a
# generic FAIL only when every other generic count is zero, the clone is
# RELEASE_COMMIT, each gitlink path in the archive holds exactly the files,
# links, link targets and bytes of its pinned submodule commit, and the
# generic counts of unexpected archive files and links equal the files
# (outside the generic allowlist) and links under those gitlink paths.
set -euo pipefail
# Logs and manifests this step writes are readable by the login user only.
umask 077

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-compare] ERROR: this step is openserverless-only" >&2
  exit 1
fi
RELEASE_COMMIT="${RELEASE_COMMIT:?Missing RELEASE_COMMIT}"
P="[openserverless-compare]"

HERE=$(cd "$(dirname "$0")" && pwd)
GENERIC="$HERE/../../generic/apache-compare-to-tag.sh"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
out="$PARTS_DIR/review-output/$NAME"
clone="$out/git-tag"
mkdir -p "$out"
glog="$out/compare-generic.log"

set +e
bash "$GENERIC" | tee "$glog"
st=("${PIPESTATUS[@]}")
set -e
generic_rc=${st[0]}
if [[ "${st[1]}" -ne 0 ]]; then
  echo "$P ERROR: could not write $glog"
  exit 1
fi

# One summary value from the generic log; a missing or repeated line fails.
count_of() {
  local key=$1 lines rc vals
  set +e
  lines=$(grep -E "^\[compare-to-tag\] ${key}: [0-9]+$" "$glog")
  rc=$?
  set -e
  if [[ "$rc" -ne 0 ]]; then
    echo "$P ERROR: generic summary ${key} missing (grep exit ${rc})" >&2
    return 1
  fi
  vals=${lines##*: }
  if [[ "$lines" == *$'\n'* || ! "$vals" =~ ^[0-9]+$ ]]; then
    echo "$P ERROR: generic summary ${key} missing or repeated" >&2
    return 1
  fi
  printf '%s' "$vals"
}

if [[ "$generic_rc" -ne 0 ]]; then
  if [[ "$generic_rc" -ne 1 ]] || ! grep -qx '\[compare-to-tag\] RESULT: FAIL' "$glog"; then
    echo "$P ERROR: generic compare did not finish (exit ${generic_rc})"
    exit 1
  fi
  for key in APPLEDOUBLE_COUNT DS_STORE_COUNT CONTENT_DIFF_COUNT; do
    v=$(count_of "$key") || exit 1
    if [[ "$v" != "0" ]]; then
      echo "$P ERROR: generic ${key} is ${v}. Not a submodule-only difference."
      exit 1
    fi
  done
  unexpected=$(count_of ONLY_ARCHIVE_UNEXPECTED) || exit 1
  link_unexpected=$(count_of LINK_UNEXPECTED) || exit 1
  echo "$P generic FAIL: ${unexpected} archive-only files, ${link_unexpected} archive-only links; checking them against the gitlinks"
else
  unexpected=0
  link_unexpected=0
  echo "$P generic compare passed; checking the gitlinks"
fi

if ! top_list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 ! -name '.*' -print); then
  echo "$P ERROR: cannot list $COMPONENT_DIR"
  exit 1
fi
if [[ -z "$top_list" || "$top_list" == *$'\n'* ]]; then
  echo "$P ERROR: expected one extracted tree"
  exit 1
fi
tree=$top_list
if [[ -L "$tree" || ! -d "$tree" || ! -r "$tree" || ! -x "$tree" ]]; then
  echo "$P ERROR: extracted tree is not a readable directory"
  exit 1
fi
if [[ ! -d "$clone/.git" ]]; then
  echo "$P ERROR: tag clone missing at $clone"
  exit 1
fi
head=$(git -C "$clone" rev-parse --verify 'HEAD^{commit}')
if [[ "$head" != "$RELEASE_COMMIT" ]]; then
  echo "$P ERROR: tag clone is ${head}, not RELEASE_COMMIT"
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Gitlinks of the pinned commit, NUL-delimited.
git -C "$clone" ls-tree -r -z "$RELEASE_COMMIT" > "$work/tree.z"
declare -A link_sha=()
while IFS= read -r -d '' entry; do
  meta=${entry%%$'\t'*}
  path=${entry#*$'\t'}
  read -r mode type sha <<< "$meta"
  [[ "$mode" == "160000" && "$type" == "commit" ]] || continue
  link_sha["$path"]=$sha
done < "$work/tree.z"
if [[ ${#link_sha[@]} -eq 0 ]]; then
  echo "$P ERROR: no gitlinks at RELEASE_COMMIT"
  exit 1
fi

# Submodule URLs from the committed .gitmodules blob, not the worktree.
declare -A name_path=()
declare -A name_url=()
git -C "$clone" config -z --blob "${RELEASE_COMMIT}:.gitmodules" \
  --get-regexp '^submodule\..*\.(path|url)$' > "$work/modules.z"
while IFS= read -r -d '' rec; do
  key=${rec%%$'\n'*}
  val=${rec#*$'\n'}
  sub=${key#submodule.}
  case "$key" in
    *.path) name_path["${sub%.path}"]=$val ;;
    *.url) name_url["${sub%.url}"]=$val ;;
  esac
done < "$work/modules.z"
declare -A link_url=()
for n in "${!name_path[@]}"; do
  link_url["${name_path[$n]}"]=${name_url[$n]:-}
done

# Type-aware, NUL-delimited manifest: "f <path>", "l <path>", or "x <path>"
# for any other non-directory entry. Link targets are compared one by one
# with readlink, so no delimiter is needed inside a record.
manifest() {
  local base=$1 dest=$2
  (cd "$base" && find . -name .git -prune -o \
    \( -type f -printf 'f %P\0' \) -o \
    \( -type l -printf 'l %P\0' \) -o \
    \( ! -type d -printf 'x %P\0' \)) > "$dest.raw"
  sort -z "$dest.raw" > "$dest"
}

fail=0
checked=0
under_links=0
links_under=0
for path in "${!link_sha[@]}"; do
  sha=${link_sha[$path]}
  url=${link_url[$path]:-}
  if [[ -z "$url" ]]; then
    echo "$P ERROR: no .gitmodules url for $path"
    exit 1
  fi
  echo "$P submodule $path $sha"
  dest="$work/sub/$path"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" fetch -q --depth 1 "$url" "$sha"
  git -C "$dest" checkout -q --detach FETCH_HEAD
  got=$(git -C "$dest" rev-parse --verify 'HEAD^{commit}')
  if [[ "$got" != "$sha" ]]; then
    echo "$P ERROR: fetched ${got} for $path, not the pinned ${sha}"
    exit 1
  fi
  if [[ -L "$tree/$path" || ! -d "$tree/$path" ]]; then
    echo "$P ERROR: archive has no directory for gitlink $path"
    fail=1
    continue
  fi
  manifest "$tree/$path" "$work/a.m"
  manifest "$dest" "$work/p.m"
  only_a=$(comm -z -23 "$work/a.m" "$work/p.m" | tr '\0' '\n')
  only_p=$(comm -z -13 "$work/a.m" "$work/p.m" | tr '\0' '\n')
  if [[ -n "$only_a" ]]; then
    echo "$P ERROR: in the archive, not in the pinned $path:"
    printf '%s\n' "$only_a" | sed -n '1,20p' | sed "s#^#$P   #"
    fail=1
  fi
  if [[ -n "$only_p" ]]; then
    echo "$P ERROR: in the pinned $path, not in the archive:"
    printf '%s\n' "$only_p" | sed -n '1,20p' | sed "s#^#$P   #"
    fail=1
  fi
  while IFS= read -r -d '' rec; do
    if [[ "$rec" == l\ * ]]; then
      links_under=$((links_under + 1))
      rel=${rec#l }
      # Whole readlink output, bytes and trailing newlines included, in files.
      if [[ -L "$dest/$rel" ]] && readlink -- "$tree/$path/$rel" > "$work/la" \
        && readlink -- "$dest/$rel" > "$work/lp" && cmp -s "$work/la" "$work/lp"; then
        checked=$((checked + 1))
      else
        echo "$P ERROR: link target differs from pinned submodule: $path/$rel"
        fail=1
      fi
      continue
    fi
    [[ "$rec" == f\ * ]] || continue
    rel=${rec#f }
    case "${rel##*/}" in
      DISCLAIMER|DEPENDENCIES) ;;
      *) under_links=$((under_links + 1)) ;;
    esac
    if ! cmp -s "$tree/$path/$rel" "$dest/$rel"; then
      echo "$P ERROR: content differs from pinned submodule: $path/$rel"
      fail=1
      continue
    fi
    checked=$((checked + 1))
  done < "$work/a.m"
done

# The generic count of unexpected archive files must be exactly the files
# under the gitlink paths: none elsewhere in the archive.
# The generic allowlist (DISCLAIMER, DEPENDENCIES) is left out of both.
if [[ "$unexpected" -ne "$under_links" ]]; then
  echo "$P ERROR: generic ONLY_ARCHIVE_UNEXPECTED is ${unexpected}, files under gitlinks are ${under_links}"
  fail=1
fi
if [[ "$link_unexpected" -ne "$links_under" ]]; then
  echo "$P ERROR: generic LINK_UNEXPECTED is ${link_unexpected}, links under gitlinks are ${links_under}"
  fail=1
fi

echo "$P SUBMODULE_FILES_MATCHED: $checked"
echo "$P SUBMODULE_FAIL: $fail"
if [[ "$fail" -ne 0 ]]; then
  echo "$P RESULT: FAIL"
  exit 1
fi
echo "$P RESULT: PASS"
exit 0
