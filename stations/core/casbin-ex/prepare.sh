#!/usr/bin/env bash
# Install Elixir 1.15.8 and OTP 26.2.5.9 under $HOME/toolchains.
# OTP is built from the upstream source against the image OpenSSL.
# core apache-rat.sh is the step that points generic RAT at Java 17 and Maven 3.9.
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
echo "[casbin-rc1] core apache-rat.sh sets JAVA_HOME and PATH for generic RAT."
echo "[casbin-rc1] This step does not change the image java alternative."
echo "[casbin-rc1] Do not prepend the JDK bin. /usr/bin/java stays the image java."
