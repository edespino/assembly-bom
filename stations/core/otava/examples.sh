#!/usr/bin/env bash
# The call asks for examples on every supported Python. This tag's CSV
# docs command is docker-compose run --build against the extracted
# Dockerfile. It does not pull apache/otava:latest.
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

out="${PARTS_DIR}/review-output/${NAME}"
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
      quote_char: "'"
EOF

fail=0
# requires-python is >=3.8,<3.11. The CI matrix is 3.8, 3.9, and 3.10.
for py in 3.8 3.9 3.10; do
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
  # This tag has no --config-file flag. load_config reads OTAVA_CONFIG.
  OTAVA_CONFIG="$cfg" "$venv/bin/otava" analyze local.sample >"$log" 2>&1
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
  echo "[otava-examples] Documented CSV command. Not pulling apache/otava:latest."
  if command -v docker-compose >/dev/null 2>&1; then
    if [[ "${run[0]}" == sudo ]]; then
      compose_cmd=(sudo docker-compose)
    else
      compose_cmd=(docker-compose)
    fi
  elif "${run[@]}" compose version >/dev/null 2>&1; then
    compose_cmd=("${run[@]}" compose)
  else
    echo "[otava-examples] ERROR: neither docker-compose nor docker compose is installed"
    fail=1
    compose_cmd=()
  fi
  if [[ ${#compose_cmd[@]} -gt 0 ]]; then
    # --rm is not in the documented command. It drops the named container so a rerun is not blocked.
    echo "[otava-examples] Command: ${compose_cmd[*]} -f examples/csv/docker-compose.yaml run --rm --build otava analyze local.sample"
    set +e
    (cd "$tree" && "${compose_cmd[@]}" -f examples/csv/docker-compose.yaml run --rm --build otava analyze local.sample) >"$out/docker-analyze.log" 2>&1
    run_rc=$?
    set -e
    echo "[otava-examples] documented example exit ${run_rc}"
    if grep -q 'LegacyKeyValueFormat' "$out/docker-analyze.log"; then
      echo "[otava-examples] Docker warned LegacyKeyValueFormat. The extracted Dockerfile uses ENV key value."
    fi
    if [[ "$run_rc" -ne 0 ]] || ! grep -q -- '-12.9%' "$out/docker-analyze.log"; then
      echo "[otava-examples] ERROR: documented example did not print the documented change point"
      tail -n 40 "$out/docker-analyze.log" || true
      fail=1
    else
      echo "[otava-examples] Documented example printed the documented -12.9% change point"
    fi
  fi
fi

if [[ "$fail" -ne 0 ]]; then
  echo "[otava-examples] RESULT: FAIL"
  exit 1
fi
echo "[otava-examples] RESULT: PASS"
exit 0
