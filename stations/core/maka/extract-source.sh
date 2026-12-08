#!/usr/bin/env bash
# Extract only the source tar. compare-to-tag requires one tree.
# The ATR set has one source tar and no other archive.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-extract-source] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
COMPONENT_DIR="$PARTS_DIR/$NAME"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
expect_src="apache-maka-${RELEASE_VERSION}-incubating-src.tar.gz"
archive="$ARTIFACT_PATH/$expect_src"

echo "[maka-extract-source] Archive: $archive"
if [[ ! -f "$archive" ]]; then
  echo "[maka-extract-source] ERROR: source archive not found"
  exit 1
fi

if ! listing=$(tar -tzf "$archive"); then
  echo "[maka-extract-source] ERROR: cannot list archive members"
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
      echo "[maka-extract-source] ERROR: unsafe archive member"
      exit 1
      ;;
  esac
  top=${member%%/*}
  if [[ "$top" == .* ]]; then
    echo "[maka-extract-source] ERROR: archive member is not under one project directory"
    exit 1
  fi
  if [[ -z "$prefix" ]]; then
    prefix=$top
  elif [[ "$top" != "$prefix" ]]; then
    echo "[maka-extract-source] ERROR: archive member ${top} is outside ${prefix}"
    exit 1
  fi
done <<< "$listing"
if [[ -z "$prefix" ]]; then
  echo "[maka-extract-source] ERROR: archive has no single project directory"
  exit 1
fi
echo "[maka-extract-source] Archive prefix: $prefix"

rm -rf "$COMPONENT_DIR"
mkdir -p "$COMPONENT_DIR"
tar -xzf "$archive" -C "$COMPONENT_DIR"

mapfile -t members < <(find "$COMPONENT_DIR" -mindepth 1 -maxdepth 1 -print)
if [[ ${#members[@]} -ne 1 ]]; then
  echo "[maka-extract-source] ERROR: expected one extracted entry, found ${#members[@]}"
  exit 1
fi
tree="${members[0]}"
if [[ -L "$tree" || ! -d "$tree" || "$(basename "$tree")" != "$prefix" ]]; then
  echo "[maka-extract-source] ERROR: extracted entry is not the archive prefix ${prefix}"
  exit 1
fi
echo "[maka-extract-source] Tree: $tree"
echo "[maka-extract-source] RESULT: PASS"
exit 0
