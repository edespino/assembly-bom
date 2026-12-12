#!/usr/bin/env bash
# Claimed Lua commands. Not run: Lua 5.1, 5.2, 5.3, LuaJIT, bench.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name lua-casbin
casbin_rc1_gpg_path
casbin_rc1_lua
casbin_rc1_one_tree
cd "$TREE"
echo "[casbin-rc1] luacheck ."
luacheck .
echo "[casbin-rc1] busted tests -o htest"
busted tests -o htest
