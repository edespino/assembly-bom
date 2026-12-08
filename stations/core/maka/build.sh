#!/usr/bin/env bash
# Build the signed source archive the way the project's own
# .github/workflows/release-compose.yml job verify-archive does: a fresh
# extract with --strip-components=1, then its commands in order, on
# ubuntu:24.04 (the job runs on ubuntu-latest). The Rocky image has no apt,
# so the build runs in a container on this host. The extract used by the
# review steps is not touched.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-build] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
archive="$ARTIFACT_PATH/apache-maka-${RELEASE_VERSION}-incubating-src.tar.gz"
here=$(cd "$(dirname "$0")" && pwd)
work="$PARTS_DIR/${NAME}-build"
image="ubuntu:24.04"

if [[ ! -f "$archive" || ! -f "${archive}.sha512" ]]; then
  echo "[maka-build] ERROR: source archive or .sha512 not found"
  exit 1
fi

if docker info >/dev/null 2>&1; then
  DOCKER=(docker)
elif sudo -n docker info >/dev/null 2>&1; then
  DOCKER=(sudo -n docker)
else
  echo "[maka-build] ERROR: docker does not answer; run prepare first"
  exit 1
fi
echo "[maka-build] docker: ${DOCKER[*]}"

# The container writes as root into the bind mount. Hand ownership back
# before removing an earlier work directory.
if [[ -d "$work" ]]; then
  "${DOCKER[@]}" run --rm -v "$work:/work" "$image" chown -R "$(id -u):$(id -g)" /work >/dev/null 2>&1 || true
  rm -rf "$work"
fi
mkdir -p "$work/candidate-source"
(cd "$ARTIFACT_PATH" && sha512sum -c "$(basename "${archive}").sha512")
tar -xzf "$archive" --strip-components=1 -C "$work/candidate-source"
cp "$here/build-in-container.sh" "$work/build-in-container.sh"
echo "[maka-build] Candidate source: $work/candidate-source"

"${DOCKER[@]}" pull -q "$image"
echo "[maka-build] IMAGE: $image $("${DOCKER[@]}" image inspect --format '{{index .RepoDigests 0}}' "$image")"

set +e
"${DOCKER[@]}" run --rm \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
  -v "$work:/work" -w /work/candidate-source \
  "$image" bash /work/build-in-container.sh
rc=$?
set -e
echo "[maka-build] CONTAINER_EXIT: $rc"
if [[ "$rc" -ne 0 ]]; then
  echo "[maka-build] RESULT: FAIL"
  exit 1
fi
echo "[maka-build] RESULT: PASS"
exit 0
