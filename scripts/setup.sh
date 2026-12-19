#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

command -v git >/dev/null 2>&1 || {
  echo "git is not on PATH" >&2
  exit 1
}

required=(
  START.md
  ADAPTERS.md
  员工工作区/ROLE.md
  员工工作区/SOP.md
  员工工作区/TOOLS.md
  员工工作区/CURRENT.md
  员工工作区/CHECKS.md
)

for file in "${required[@]}"; do
  if [ ! -f "$file" ]; then
    echo "Missing kit file: $file" >&2
    exit 1
  fi
done
