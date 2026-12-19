#!/usr/bin/env bash
# Runs as vercel-sandbox during create. Points the checkout at the requested ref.
# The askpass file reads GH_TOKEN from the environment and does not store it.
set -euo pipefail

: "${ORCA_PROJECT_ROOT:?}"
: "${ORCA_REPO_REF:?}"

export PATH="/usr/local/bin:/opt/orca-server/bin:${PATH:-}"
export GIT_TERMINAL_PROMPT=0

cd "${ORCA_PROJECT_ROOT}"

askpass="${HOME}/bin/git-askpass"
mkdir -p "${HOME}/bin"
cat >"${askpass}" <<'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' x-access-token ;;
  *Password*) printf '%s\n' "${GH_TOKEN:-}" ;;
esac
EOF
chmod 700 "${askpass}"
git config --global core.askPass "${askpass}"
git config --global --unset-all credential.helper || true
export GIT_ASKPASS="${askpass}"

branch="${ORCA_REPO_REF#refs/heads/}"
git fetch origin "${branch}"
if [ -n "${ORCA_REPO_REF_HEAD:-}" ]; then
  git checkout --detach "${ORCA_REPO_REF_HEAD}"
else
  git checkout -B "${branch}" FETCH_HEAD
fi
