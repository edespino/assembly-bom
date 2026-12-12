#!/usr/bin/env bash
# Casbin Elixir has no project RAT config. Run generic RAT with the pinned
# Java 17 and Maven 3.9. Exports die with this process. The image java
# alternative is unchanged. Language prepare stays after this step.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_gpg_path
casbin_rc1_java17
casbin_rc1_maven
export JAVA_HOME="${CASBIN_RC1_ROOT}/jdk-17"
export PATH="${CASBIN_RC1_ROOT}/maven/bin:${JAVA_HOME}/bin:${PATH}"
if [[ ! -x "${JAVA_HOME}/bin/java" || ! -x "${CASBIN_RC1_ROOT}/maven/bin/mvn" ]]; then
  echo "[casbin-rc1] pinned Java 17 or Maven is not executable" >&2
  exit 1
fi
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../generic" && pwd)/apache-rat.sh"
