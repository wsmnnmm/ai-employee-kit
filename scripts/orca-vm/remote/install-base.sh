#!/usr/bin/env bash
# Runs inside a fresh node24 sandbox as root. Installs tools and clones the kit.
# Does not start `orca-ide serve` and does not log Codex in. A snapshot taken
# after the first serve would share one pairing identity across every workspace.
set -euo pipefail

: "${ORCA_PROJECT_ROOT:?}"
: "${ORCA_REPO_URL:?}"
: "${ORCA_REPO_REF:?}"

if [ "$(id -u)" -ne 0 ]; then
  echo "install-base.sh must run under vercel sandbox exec --sudo" >&2
  exit 1
fi

dnf install -y git tar gzip ca-certificates
if ! command -v curl >/dev/null 2>&1; then
  dnf install -y curl-minimal
fi

if ! command -v gh >/dev/null 2>&1; then
  curl -fsSL https://cli.github.com/packages/rpm/gh-cli.repo -o /etc/yum.repos.d/gh-cli.repo
  dnf install -y gh
fi

# Pinned to the desktop app this recipe was written against (Orca 1.4.314).
# Checksums are embedded so a swapped checksum file cannot bless a swapped archive.
orca_version="1.4.314"
arch="$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')"
case "${arch}" in
  x64) orca_sha="4ca1aec3f1234d2aa7102858b7592d131fdb42571f76baa1767d9bb6b8f2d0fe" ;;
  arm64) orca_sha="6ca614cfc473d7b1a7de038b2206e7b9b859594845567ad22cccf287c4ee3631" ;;
  *)
    echo "Unsupported architecture: ${arch}" >&2
    exit 1
    ;;
esac

workdir="$(mktemp -d)"
archive="orca-server-linux-${arch}.tar.gz"
curl -fsSL -o "${workdir}/${archive}" \
  "https://github.com/stablyai/orca/releases/download/v${orca_version}/${archive}"
(
  cd "${workdir}"
  printf '%s  %s\n' "${orca_sha}" "${archive}" | sha256sum --check -
)
mkdir -p /opt/orca-server
tar -xzf "${workdir}/${archive}" -C /opt/orca-server --strip-components=1
chmod -R a+rX /opt/orca-server
ln -sfn /opt/orca-server/bin/orca-ide /usr/local/bin/orca-ide
rm -rf "${workdir}"

sandbox_home="$(getent passwd vercel-sandbox | cut -d: -f6)"
if [ -z "${sandbox_home}" ] || [ ! -d "${sandbox_home}" ]; then
  echo "vercel-sandbox home directory is missing" >&2
  exit 1
fi

# Preserve GH_TOKEN and GIT_ASKPASS. `su -` would drop them.
export GIT_TERMINAL_PROMPT=0
if [ -n "${GH_TOKEN:-}" ]; then
  askpass="$(mktemp)"
  cat >"${askpass}" <<'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' x-access-token ;;
  *Password*) printf '%s\n' "$GH_TOKEN" ;;
esac
EOF
  chmod 700 "${askpass}"
  export GIT_ASKPASS="${askpass}"
fi

su -m vercel-sandbox -s /bin/bash -c 'curl -fsSL https://chatgpt.com/codex/install.sh | sh'
codex_bin="$(su -m vercel-sandbox -s /bin/bash -c 'command -v codex' || true)"
if [ -z "${codex_bin}" ]; then
  codex_bin="$(find "${sandbox_home}" -maxdepth 4 -type f -name codex -perm -111 -print -quit)"
fi
if [ -z "${codex_bin}" ]; then
  echo "Codex install finished but the codex binary was not found" >&2
  exit 1
fi
ln -sfn "${codex_bin}" /usr/local/bin/codex

case "${ORCA_REPO_URL}${ORCA_REPO_REF}${ORCA_PROJECT_ROOT}" in
  *\'*)
    echo "repo URL, ref, and project root cannot contain a single quote" >&2
    exit 1
    ;;
esac

install -d -o vercel-sandbox -g vercel-sandbox "$(dirname "${ORCA_PROJECT_ROOT}")"
su -m vercel-sandbox -s /bin/bash -c \
  "git -c credential.helper= clone --branch '${ORCA_REPO_REF}' '${ORCA_REPO_URL}' '${ORCA_PROJECT_ROOT}'"

if [ -n "${askpass:-}" ]; then
  rm -f "${askpass}"
  unset GIT_ASKPASS GH_TOKEN
fi

test -x /opt/orca-server/bin/orca-ide
test -x /usr/local/bin/codex
test -d "${ORCA_PROJECT_ROOT}/.git"
command -v git >/dev/null
command -v gh >/dev/null
echo "Base image tools are installed. Codex is not signed in, and orca-ide serve has not run." >&2
