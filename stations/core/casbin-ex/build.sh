#!/usr/bin/env bash
# Claimed Elixir build commands from RELEASING.md. mix test is the test step.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-ex
casbin_rc1_gpg_path
casbin_rc1_elixir
casbin_rc1_one_tree
cd "$TREE"
echo "[casbin-rc1] ${CASBIN_RC1_MIX} local.hex --force"
"${CASBIN_RC1_MIX}" local.hex --force
echo "[casbin-rc1] ${CASBIN_RC1_MIX} local.rebar --force"
"${CASBIN_RC1_MIX}" local.rebar --force
echo "[casbin-rc1] ${CASBIN_RC1_MIX} deps.get"
"${CASBIN_RC1_MIX}" deps.get
echo "[casbin-rc1] ${CASBIN_RC1_MIX} format --check-formatted"
"${CASBIN_RC1_MIX}" format --check-formatted
echo "[casbin-rc1] ${CASBIN_RC1_MIX} deps.compile"
"${CASBIN_RC1_MIX}" deps.compile
echo "[casbin-rc1] ${CASBIN_RC1_MIX} compile --warnings-as-errors"
"${CASBIN_RC1_MIX}" compile --warnings-as-errors
