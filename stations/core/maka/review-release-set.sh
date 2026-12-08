#!/usr/bin/env bash
# ATR revision 00002 stages one source tar and no binary.
# Do not run apache-validate-release-structure: it requires rcN in the last
# path component of RELEASE_URL, and the ATR path ends in the version.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-review-release-set] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
expect_src="apache-maka-${RELEASE_VERSION}-incubating-src.tar.gz"

mapfile -t src < <(sed '/^$/d' "$ARTIFACT_PATH/.discovered-src-artifacts")
mapfile -t bin < <(sed '/^$/d' "$ARTIFACT_PATH/.discovered-bin-artifacts")

echo "[maka-review-release-set] Source artifacts: ${#src[@]}"
for name in "${src[@]}"; do echo "[maka-review-release-set]   $name"; done
echo "[maka-review-release-set] Other artifacts: ${#bin[@]}"
for name in "${bin[@]}"; do echo "[maka-review-release-set]   $name"; done

fail=0
if [[ ${#src[@]} -ne 1 || "${src[0]}" != "$expect_src" ]]; then
  echo "[maka-review-release-set] ERROR: expected exactly $expect_src"
  fail=1
fi
if [[ ${#bin[@]} -ne 0 ]]; then
  echo "[maka-review-release-set] ERROR: the call stages only the source archive"
  fail=1
fi
case "$expect_src" in
  *incubating*) echo "[maka-review-release-set] incubating in filename: $expect_src" ;;
esac

if [[ "$fail" -ne 0 ]]; then
  echo "[maka-review-release-set] RESULT: FAIL"
  exit 1
fi
echo "[maka-review-release-set] RESULT: PASS"
exit 0
