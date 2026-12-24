#!/usr/bin/env bash
# Size and SHA-512 of the signed source archive. The pin is the component
# env. The checksum sidecar is not the pin.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "seata-go" ]]; then
  echo "[seata-go-identity] ERROR: this step is seata-go-only" >&2
  exit 1
fi

expected_size="${EXPECTED_SIZE:?Missing EXPECTED_SIZE}"
expected_sha="${EXPECTED_SHA512:?Missing EXPECTED_SHA512}"
archive_name="apache-seata-go-v2.2.0-incubating-src.tar.gz"
parts="${PARTS_DIR:-$HOME/bom-parts}"
artifacts="${ARTIFACTS_DIR:-${NAME}-artifacts}"
archive="$parts/$artifacts/$archive_name"

if [[ -L "$archive" || ! -f "$archive" ]]; then
  echo "[seata-go-identity] ERROR: archive missing: $archive"
  exit 1
fi

size=$(wc -c < "$archive" | tr -d '[:space:]')
actual=$(sha512sum "$archive" | awk '{print $1}')
echo "[seata-go-identity] SIZE: $size"
if [[ "$size" != "$expected_size" ]]; then
  echo "[seata-go-identity] ERROR: size $size != EXPECTED_SIZE"
  exit 1
fi
if [[ "$actual" != "$expected_sha" ]]; then
  echo "[seata-go-identity] ERROR: SHA-512 != EXPECTED_SHA512"
  exit 1
fi
echo "[seata-go-identity] SHA512: match"

sidecar="$archive.sha512"
if [[ -f "$sidecar" && ! -L "$sidecar" ]]; then
  side=$(awk 'NF { print $1; exit }' "$sidecar")
  if [[ "$side" != "$actual" ]]; then
    echo "[seata-go-identity] ERROR: sidecar disagrees with the archive bytes"
    exit 1
  fi
  echo "[seata-go-identity] SIDECAR: agrees"
else
  echo "[seata-go-identity] SIDECAR: absent"
fi
echo "[seata-go-identity] RESULT: PASS"
exit 0
