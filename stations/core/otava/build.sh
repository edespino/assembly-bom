#!/usr/bin/env bash
# Install from the extracted source archive, not from PyPI and not from git.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "otava" ]]; then
  echo "[otava-build] ERROR: this step is otava-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
export PATH="${HOME}/opt/uv:${PATH}"
mapfile -t trees < <(find "$PARTS_DIR/$NAME" -mindepth 1 -maxdepth 1 -type d ! -name '.*')
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[otava-build] ERROR: expected one extracted tree, found ${#trees[@]}"
  printf '%s\n' "${trees[@]}"
  exit 1
fi
tree=${trees[0]}
echo "[otava-build] Source tree: $tree"
test -f "$tree/pyproject.toml"

# This tag's requires-python is >=3.8,<3.11. 3.12 is not a supported install.
venv="${PARTS_DIR}/review-output/${NAME}/venv-3.10"
rm -rf "$venv"
uv venv --python 3.10 "$venv"
uv pip install --python "$venv/bin/python" "$tree"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
version=$("$venv/bin/python" -c 'import importlib.metadata as m; print(m.version("apache-otava"))')
echo "[otava-build] Installed apache-otava ${version} from the extracted tree"
if [[ "$version" != "$RELEASE_VERSION" ]]; then
  echo "[otava-build] ERROR: installed version ${version} is not ${RELEASE_VERSION}"
  exit 1
fi
if [[ "$version" == *incubating* ]]; then
  echo "[otava-build] ERROR: installed version contains incubating: ${version}"
  exit 1
fi
echo "[otava-build] Package version matches ${RELEASE_VERSION} and does not contain incubating"
"$venv/bin/otava" --help >/dev/null
echo "[otava-build] otava --help exited 0"
echo "[otava-build] RESULT: PASS"
exit 0
