#!/usr/bin/env bash
# Install Elixir 1.15.8 on OTP 26, Java 17, and Maven 3.9 under $HOME/toolchains.
# There is no core apache-rat.sh for this component, so generic apache-rat runs.
# This step does not write the extract and does not change the image java alternative.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_gpg_path
casbin_rc1_elixir
casbin_rc1_java17
casbin_rc1_maven
echo "[casbin-rc1] elixir: $(command -v elixir) $(elixir --short-version)"
echo "[casbin-rc1] erl: $(command -v erl)"
echo "[casbin-rc1] JAVA_HOME for the later wrapper: ${CASBIN_RC1_ROOT}/jdk-17"
echo "[casbin-rc1] maven bin for the later wrapper: ${CASBIN_RC1_ROOT}/maven/bin"
echo "[casbin-rc1] generic apache-rat reads mvn on PATH and JAVA_HOME."
echo "[casbin-rc1] This step does not change the image java alternative."
echo "[casbin-rc1] Do not prepend the JDK bin. /usr/bin/java stays the image java."
