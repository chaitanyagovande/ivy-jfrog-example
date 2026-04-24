#!/usr/bin/env bash
# Backwards-compatible wrapper. The real build script now lives in
# scripts/build.sh (matching the conda-hello-world layout).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${SCRIPT_DIR}/scripts/build.sh" "$@"
