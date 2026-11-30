#!/usr/bin/env bash
# The call asks for examples on every supported Python. The CSV docs command
# pulls apache/otava:latest. That image is not this candidate. Build the
# image from the extracted Dockerfile and run the same analyze command.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "otava" ]]; then
  echo "[otava-examples] ERROR: this step is otava-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
export PATH="${HOME}/opt/uv:${PATH}"
# assemble.sh exports BRANCH from a missing yaml key as the string null.
# Otava reads that as --branch. The CSV example has no branch column.
unset BRANCH
mapfile -t trees < <(find "$PARTS_DIR/$NAME" -mindepth 1 -maxdepth 1 -type d ! -name '.*')
if [[ ${#trees[@]} -ne 1 ]]; then
  echo "[otava-examples] ERROR: expected one extracted tree, found ${#trees[@]}"
  exit 1
fi
tree=${trees[0]}
sample="$tree/examples/csv/data/local_sample.csv"
test -f "$sample"

out="${HOME}/bom-parts/review-output/${NAME}"
mkdir -p "$out"
cfg="$out/csv-example.yaml"
cat > "$cfg" <<EOF
tests:
  local.sample:
    type: csv
    file: ${sample}
    time_column: time
    attributes: [commit]
    metrics: [metric1, metric2]
    csv_options:
      delimiter: ","
      quotechar: "'"
EOF

fail=0
for py in 3.10 3.11 3.12 3.13 3.14; do
  venv="$out/venv-${py}"
  rm -rf "$venv"
  echo "[otava-examples] Installing source into Python ${py}"
  if ! uv venv --python "$py" "$venv"; then
    echo "[otava-examples] ERROR: no interpreter for ${py}"
    fail=1
    continue
  fi
  if ! uv pip install --python "$venv/bin/python" "$tree"; then
    echo "[otava-examples] ERROR: source install failed on ${py}"
    fail=1
    continue
  fi
  log="$out/analyze-${py}.log"
  set +e
  OTAVA_CONFIG="$cfg" "$venv/bin/otava" --config-file "$cfg" analyze local.sample >"$log" 2>&1
  rc=$?
  set -e
  echo "[otava-examples] Python ${py} analyze exit ${rc}"
  if [[ "$rc" -ne 0 ]] || ! grep -q -- '-12.9%' "$log"; then
    echo "[otava-examples] ERROR: Python ${py} did not print the documented change point"
    tail -n 20 "$log" || true
    fail=1
  else
    echo "[otava-examples] Python ${py} printed the documented -12.9% change point"
  fi
done

docker_bin=$(command -v docker || true)
if [[ -z "$docker_bin" ]]; then
  echo "[otava-examples] ERROR: docker is not on this image"
  fail=1
else
  if ! docker info >/dev/null 2>&1; then
    sudo systemctl start docker
  fi
  run=(docker)
  if ! docker info >/dev/null 2>&1; then
    run=(sudo docker)
  fi
  echo "[otava-examples] Building the extracted Dockerfile. Not pulling apache/otava:latest."
  set +e
  "${run[@]}" build -t otava-rc2-review "$tree" >"$out/docker-build.log" 2>&1
  build_rc=$?
  set -e
  echo "[otava-examples] docker build exit ${build_rc}"
  if grep -q 'LegacyKeyValueFormat' "$out/docker-build.log"; then
    echo "[otava-examples] Docker warned LegacyKeyValueFormat. The extracted Dockerfile uses ENV key value."
  fi
  if [[ "$build_rc" -ne 0 ]]; then
    echo "[otava-examples] ERROR: docker build failed"
    tail -n 30 "$out/docker-build.log" || true
    fail=1
  else
    set +e
    "${run[@]}" run --rm \
      -e OTAVA_CONFIG=/config/otava.yaml \
      -v "$tree/examples/csv/data:/data:ro" \
      -v "$tree/examples/csv/config:/config:ro" \
      otava-rc2-review analyze local.sample >"$out/docker-analyze.log" 2>&1
    run_rc=$?
    set -e
    echo "[otava-examples] docker analyze exit ${run_rc}"
    if [[ "$run_rc" -ne 0 ]] || ! grep -q -- '-12.9%' "$out/docker-analyze.log"; then
      echo "[otava-examples] ERROR: image built from this source did not print the documented change point"
      tail -n 30 "$out/docker-analyze.log" || true
      fail=1
    else
      echo "[otava-examples] Image built from this source printed the documented -12.9% change point"
    fi
  fi
fi

if [[ "$fail" -ne 0 ]]; then
  echo "[otava-examples] RESULT: FAIL"
  exit 1
fi
echo "[otava-examples] RESULT: PASS"
exit 0
