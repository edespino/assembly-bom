#!/usr/bin/env bash
# RAT 0.18 needs Java 17 and Maven 3.9. The image default stays Java 8.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "otava" ]]; then
  echo "[otava-apache-rat] ERROR: this step is otava-only (NAME=${NAME})" >&2
  exit 1
fi

export JAVA_HOME="${HOME}/opt/java-17"
export PATH="${HOME}/opt/maven/bin:${JAVA_HOME}/bin:${PATH}"
if [[ ! -x "${JAVA_HOME}/bin/java" || ! -x "${HOME}/opt/maven/bin/mvn" ]]; then
  echo "[otava-apache-rat] ERROR: prepare did not install Java 17 or Maven 3.9"
  exit 1
fi
echo "[otava-apache-rat] JAVA_HOME=${JAVA_HOME}"
echo "[otava-apache-rat] java: $("${JAVA_HOME}/bin/java" -version 2>&1 | head -1)"
echo "[otava-apache-rat] mvn: $(mvn -version | head -1)"

root=$(cd "$(dirname "$0")/../../.." && pwd)
bash "${root}/stations/generic/apache-rat.sh"
