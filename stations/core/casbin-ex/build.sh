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
echo "[casbin-rc1] mix local.hex --force"
mix local.hex --force
echo "[casbin-rc1] mix local.rebar --force"
mix local.rebar --force
echo "[casbin-rc1] mix deps.get"
mix deps.get
echo "[casbin-rc1] mix format --check-formatted"
mix format --check-formatted
echo "[casbin-rc1] mix deps.compile"
mix deps.compile
echo "[casbin-rc1] mix compile --warnings-as-errors"
mix compile --warnings-as-errors
