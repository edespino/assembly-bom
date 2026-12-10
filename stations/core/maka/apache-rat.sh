#!/usr/bin/env bash
# RAT 0.18 needs Java 17 and Maven 3.9. The image default stays Java 8.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "maka" ]]; then
  echo "[maka-apache-rat] ERROR: this step is maka-only (NAME=${NAME})" >&2
  exit 1
fi

export JAVA_HOME="${HOME}/opt/java-17"
export PATH="${HOME}/opt/maven/bin:${JAVA_HOME}/bin:${PATH}"
if [[ ! -x "${JAVA_HOME}/bin/java" || ! -x "${HOME}/opt/maven/bin/mvn" ]]; then
  echo "[maka-apache-rat] ERROR: prepare did not install Java 17 or Maven 3.9"
  exit 1
fi
echo "[maka-apache-rat] JAVA_HOME=${JAVA_HOME}"
java_v=$("${JAVA_HOME}/bin/java" -version 2>&1)
mvn_v=$(mvn -version 2>&1)
echo "[maka-apache-rat] java: ${java_v%%$'\n'*}"
echo "[maka-apache-rat] mvn: ${mvn_v%%$'\n'*}"

root=$(cd "$(dirname "$0")/../../.." && pwd)
bash "${root}/stations/generic/apache-rat.sh"
