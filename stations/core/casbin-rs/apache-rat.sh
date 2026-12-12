#!/usr/bin/env bash
# RAT 0.18 jar scan for Casbin Rust. Reads .rat-excludes.
# Generic Maven RAT is not used for this component.
set -euo pipefail
IFS=$'\n\t'
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib" && pwd)/casbin-rc1-tools.sh"
casbin_rc1_require_name casbin-rs
casbin_rc1_gpg_path
casbin_rc1_rat_jar_scan
