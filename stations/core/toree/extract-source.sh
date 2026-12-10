#!/usr/bin/env bash
# Extract only the source tar. compare-to-tag requires one tree.
# The bin tar and the pip sdists are reviewed by review-release-set, outside this tree.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "toree" ]]; then
  echo "[toree-extract-source] ERROR: this step is toree-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
COMPONENT_DIR="$PARTS_DIR/$NAME"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
expect_src="apache-toree-${RELEASE_VERSION}-incubating-src.tar.gz"
archive="$ARTIFACT_PATH/$expect_src"

echo "[toree-extract-source] Archive: $archive"
if [[ ! -f "$archive" ]]; then
  echo "[toree-extract-source] ERROR: source archive not found"
  exit 1
fi

if ! listing=$(tar -tzf "$archive"); then
  echo "[toree-extract-source] ERROR: cannot list archive members"
  exit 1
fi
# Only regular files and directories are allowed: a link (symbolic or hard)
# could point outside the tree, and a device or FIFO is not source. This
# archive has none, so any other member type fails the step before extraction.
if ! verbose=$(tar -tvzf "$archive"); then
  echo "[toree-extract-source] ERROR: cannot list archive members"
  exit 1
fi
# Scan the whole listing without a pipe: grep 0 is a link, 1 is none, other
# is a scan failure.
set +e
grep -q '^[^-d]' <<< "$verbose"
link_rc=$?
set -e
if [[ "$link_rc" -eq 0 ]]; then
  echo "[toree-extract-source] ERROR: archive contains members other than regular files and directories"
  exit 1
elif [[ "$link_rc" -ne 1 ]]; then
  echo "[toree-extract-source] ERROR: link scan failed (grep exit ${link_rc})"
  exit 1
fi
prefix=""
while IFS= read -r member; do
  [[ -z "$member" ]] && continue
  member=${member#./}
  member=${member%/}
  [[ -z "$member" ]] && continue
  case "$member" in
    /*|..|../*|*/..|*/../*)
      echo "[toree-extract-source] ERROR: unsafe archive member"
      exit 1
      ;;
  esac
  top=${member%%/*}
  if [[ "$top" == .* ]]; then
    echo "[toree-extract-source] ERROR: archive member is not under one project directory"
    exit 1
  fi
  if [[ -z "$prefix" ]]; then
    prefix=$top
  elif [[ "$top" != "$prefix" ]]; then
    echo "[toree-extract-source] ERROR: archive member ${top} is outside ${prefix}"
    exit 1
  fi
done <<< "$listing"
if [[ -z "$prefix" ]]; then
  echo "[toree-extract-source] ERROR: archive has no single project directory"
  exit 1
fi
echo "[toree-extract-source] Archive prefix: $prefix"

rm -rf "$COMPONENT_DIR"
mkdir -p "$COMPONENT_DIR"
tar -xzf "$archive" -C "$COMPONENT_DIR"

if ! top_list=$(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -print); then
  echo "[toree-extract-source] ERROR: cannot list $COMPONENT_DIR"
  exit 1
fi
members=()
[[ -n "$top_list" ]] && mapfile -t members <<< "$top_list"
if [[ ${#members[@]} -ne 1 ]]; then
  echo "[toree-extract-source] ERROR: expected one extracted entry, found ${#members[@]}"
  exit 1
fi
tree="${members[0]}"
if [[ -L "$tree" || ! -d "$tree" || "$(basename "$tree")" != "$prefix" ]]; then
  echo "[toree-extract-source] ERROR: extracted entry is not the archive prefix ${prefix}"
  exit 1
fi
if [[ ! -r "$tree" || ! -x "$tree" ]]; then
  echo "[toree-extract-source] ERROR: extracted tree is not readable and searchable"
  exit 1
fi
# Every directory readable and searchable, every file readable, no symlink,
# no file with a second hard link.
if ! bad=$(cd "$tree" && find . \( -type l -o -type f -links +1 -o -type d \( ! -readable -o ! -executable \) -o -type f ! -readable \) -print -quit); then
  echo "[toree-extract-source] ERROR: find could not walk the extracted tree"
  exit 1
fi
if [[ -n "$bad" ]]; then
  echo "[toree-extract-source] ERROR: unreadable entry, symlink or hard link in the extracted tree: ${bad#./}"
  exit 1
fi
echo "[toree-extract-source] Tree: $tree"
echo "[toree-extract-source] RESULT: PASS"
exit 0
