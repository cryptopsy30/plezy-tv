#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export HOME="$ROOT/.tooling/home"
export XDG_CONFIG_HOME="$ROOT/.tooling/config"
export PUB_CACHE="$ROOT/.tooling/pub-cache"
export GH_CONFIG_DIR="$ROOT/.tooling/gh-config"
export PATH="$ROOT/.tooling/flutter/bin:$ROOT/.tooling/gh/bin:$PATH"

mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$PUB_CACHE" "$GH_CONFIG_DIR"

exec "$@"
