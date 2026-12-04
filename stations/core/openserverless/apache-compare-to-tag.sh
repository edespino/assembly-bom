#!/usr/bin/env bash
# Parent-tag compare, then the nine gitlinks. The signed archive includes
# the submodule trees. The generic step treats those files as unexpected
# because a parent clone does not expand gitlinks. A byte match to the
# pinned submodule commit is the tag. A content mismatch still fails.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "openserverless" ]]; then
  echo "[openserverless-compare] ERROR: this step is openserverless-only (NAME=${NAME})" >&2
  exit 1
fi

HERE=$(cd "$(dirname "$0")" && pwd)
GENERIC="$HERE/../../generic/apache-compare-to-tag.sh"
PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
COMPONENT_DIR="$PARTS_DIR/$NAME"
out="$PARTS_DIR/review-output/$NAME"
clone="$out/git-tag"
mkdir -p "$out"

set +e
bash "$GENERIC" | tee "$out/compare-generic.log"
generic_rc=${PIPESTATUS[0]}
set -e
if [[ "$generic_rc" -eq 0 ]]; then
  echo "[openserverless-compare] generic compare passed"
  exit 0
fi
if ! grep -q 'CONTENT_DIFF_COUNT: 0' "$out/compare-generic.log"; then
  echo "[openserverless-compare] ERROR: parent content differs. Not a submodule-only miss."
  exit 1
fi

mapfile -t trees < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print)
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[openserverless-compare] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree="${trees[0]}"
if [[ ! -d "$clone/.git" ]]; then
  echo "[openserverless-compare] ERROR: tag clone missing at $clone"
  exit 1
fi

declare -A link_sha=()
declare -A link_url=()
while read -r mode _ sha path; do
  [[ "$mode" == "160000" ]] || continue
  link_sha["$path"]="$sha"
done < <(git -C "$clone" ls-tree -r HEAD)
while IFS= read -r line || [[ -n "$line" ]]; do
  if [[ "$line" =~ ^[[:space:]]*path[[:space:]]*=[[:space:]]*(.+)$ ]]; then
    current_path="${BASH_REMATCH[1]}"
  elif [[ "$line" =~ ^[[:space:]]*url[[:space:]]*=[[:space:]]*(.+)$ && -n "${current_path:-}" ]]; then
    link_url["$current_path"]="${BASH_REMATCH[1]}"
  fi
done < "$clone/.gitmodules"

list_files() {
  local base=$1
  find "$base" -type f ! -path '*/.git/*' -printf '%P\n' | sort
}

archive_list=$(mktemp)
tag_list=$(mktemp)
trap 'rm -f "$archive_list" "$tag_list"' EXIT
list_files "$tree" > "$archive_list"
list_files "$clone" > "$tag_list"
mapfile -t only_archive < <(comm -23 "$archive_list" "$tag_list")

work=$(mktemp -d)
fail=0
checked=0
for path in "${!link_sha[@]}"; do
  sha="${link_sha[$path]}"
  url="${link_url[$path]:-}"
  if [[ -z "$url" ]]; then
    echo "[openserverless-compare] ERROR: no .gitmodules url for $path"
    exit 1
  fi
  echo "[openserverless-compare] submodule $path $sha"
  dest="$work/$path"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "$url"
  git -C "$dest" fetch --depth 1 origin "$sha"
  git -C "$dest" checkout -q FETCH_HEAD
done

for rel in "${only_archive[@]}"; do
  top="${rel%%/*}"
  if [[ -z "${link_sha[$top]:-}" || "$rel" != */* ]]; then
    echo "[openserverless-compare] ERROR: archive file is not under a gitlink: $rel"
    fail=1
    continue
  fi
  src="$tree/$rel"
  sub="${rel#*/}"
  pinned="$work/$top/$sub"
  if [[ ! -f "$pinned" ]]; then
    echo "[openserverless-compare] ERROR: not in pinned submodule commit: $rel"
    fail=1
    continue
  fi
  if ! cmp -s "$src" "$pinned"; then
    echo "[openserverless-compare] ERROR: content differs from pinned submodule: $rel"
    fail=1
    continue
  fi
  checked=$((checked + 1))
done
rm -rf "$work"
echo "[openserverless-compare] SUBMODULE_FILES_MATCHED: $checked"
echo "[openserverless-compare] SUBMODULE_FAIL: $fail"
if [[ "$fail" -ne 0 ]]; then
  echo "[openserverless-compare] RESULT: FAIL"
  exit 1
fi
echo "[openserverless-compare] RESULT: PASS"
exit 0
