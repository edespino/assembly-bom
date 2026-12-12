#!/usr/bin/env bash
# Bind generic key policy to the artifact directory discover and extract
# use for lua-casbin. The signer pin must be 8 or 16 hex characters before
# generic policy runs. Every discovery manifest entry must have its archive
# and signature there. Other directories are not a pass.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name lua-casbin
casbin_rc1_bind_discovered_signatures
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../generic" && pwd)/apache-key-policy.sh"
