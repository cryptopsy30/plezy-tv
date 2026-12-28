#!/usr/bin/env bash
set -euo pipefail

WORKTREE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

# Resolve the primary repository root so linked git worktrees under
# `.worktrees/<branch>` share `.tooling/` (Flutter SDK, gh CLI, pub-cache)
# automatically without per-worktree symlinks.
GIT_COMMON_DIR="$(git -C "$WORKTREE_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
if [[ -n "$GIT_COMMON_DIR" && "$GIT_COMMON_DIR" == */.git ]]; then
  MAIN_ROOT="${GIT_COMMON_DIR%/.git}"
else
  MAIN_ROOT="$WORKTREE_ROOT"
fi
if [[ ! -d "$MAIN_ROOT/.tooling" && -d "$WORKTREE_ROOT/.tooling" ]]; then
  MAIN_ROOT="$WORKTREE_ROOT"
fi

# Capture host Git author/committer identity before redirecting HOME into
# `.tooling/home` so `env.sh git commit` works inside sandboxed sessions.
if [[ -z "${GIT_AUTHOR_NAME:-}" ]]; then
  host_git_name="$(git -C "$WORKTREE_ROOT" config user.name 2>/dev/null || true)"
  if [[ -n "$host_git_name" ]]; then
    export GIT_AUTHOR_NAME="$host_git_name"
    export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$host_git_name}"
  fi
fi
if [[ -z "${GIT_AUTHOR_EMAIL:-}" ]]; then
  host_git_email="$(git -C "$WORKTREE_ROOT" config user.email 2>/dev/null || true)"
  if [[ -n "$host_git_email" ]]; then
    export GIT_AUTHOR_EMAIL="$host_git_email"
    export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$host_git_email}"
  fi
fi

export HOME="$MAIN_ROOT/.tooling/home"
export XDG_CONFIG_HOME="$MAIN_ROOT/.tooling/config"
export PUB_CACHE="$MAIN_ROOT/.tooling/pub-cache"
export GH_CONFIG_DIR="$MAIN_ROOT/.tooling/gh-config"
export PATH="$MAIN_ROOT/.tooling/flutter/bin:$MAIN_ROOT/.tooling/gh/bin:$PATH"

mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$PUB_CACHE" "$GH_CONFIG_DIR"

# Seed `.dart_tool/package_config.json` in fresh linked worktrees so offline
# sandboxed `dart analyze`, `dart run`, and `flutter test --no-pub` work without
# needing network access for git-sourced pub dependencies.
if [[ "$WORKTREE_ROOT" != "$MAIN_ROOT" && ! -f "$WORKTREE_ROOT/.dart_tool/package_config.json" && -f "$MAIN_ROOT/.dart_tool/package_config.json" ]]; then
  mkdir -p "$WORKTREE_ROOT/.dart_tool"
  cp "$MAIN_ROOT/.dart_tool/package_config.json" "$WORKTREE_ROOT/.dart_tool/package_config.json"
  for plugin_meta in .flutter-plugins .flutter-plugins-dependencies; do
    if [[ -f "$MAIN_ROOT/$plugin_meta" && ! -f "$WORKTREE_ROOT/$plugin_meta" ]]; then
      cp "$MAIN_ROOT/$plugin_meta" "$WORKTREE_ROOT/$plugin_meta"
    fi
  done
fi

exec "$@"
