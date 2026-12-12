#!/usr/bin/env bash
# Install Lua 5.4, LuaRocks, Java 17, and Maven 3.9 under $HOME/toolchains.
# core apache-rat.sh is the step that points generic RAT at that Java and Maven.
# This step does not write the extract and does not change the image java alternative.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name lua-casbin
casbin_rc1_gpg_path
casbin_rc1_lua
casbin_rc1_java17
casbin_rc1_maven
echo "[casbin-rc1] lua: $(command -v lua)"
lua -v
echo "[casbin-rc1] JAVA_HOME for the later wrapper: ${CASBIN_RC1_ROOT}/jdk-17"
echo "[casbin-rc1] maven bin for the later wrapper: ${CASBIN_RC1_ROOT}/maven/bin"
echo "[casbin-rc1] core apache-rat.sh sets JAVA_HOME and PATH for generic RAT."
echo "[casbin-rc1] This step does not change the image java alternative."
echo "[casbin-rc1] Do not prepend the JDK bin. /usr/bin/java stays the image java."
