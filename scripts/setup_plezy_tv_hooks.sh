#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

chmod +x .githooks-plezy-tv/pre-commit .agents/skills/plezy-tv-dev/scripts/env.sh scripts/checks/check_plezy_tv_builds_workflow.py
git config core.hooksPath .githooks-plezy-tv

echo "Installed Plezy TV low-RAM pre-commit hook (.githooks-plezy-tv/pre-commit)."
