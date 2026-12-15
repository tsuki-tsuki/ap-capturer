#!/bin/bash
set -euo pipefail
exec "$(dirname "$0")/../plugin/build.sh" "$@"
