#!/usr/bin/env bash
# Starts the headless server and prints its recipe JSON on stdout.
# setsid --fork so the server survives this exec. Flags match `orca serve`.
set -euo pipefail

: "${ORCA_PORT:?}"
: "${ORCA_PROJECT_ROOT:?}"
: "${ORCA_PAIRING_ADDRESS:?}"

export PATH="/opt/orca-server/bin:/usr/local/bin:/vercel/runtimes/node24/bin:${PATH:-}"

node_bin="$(command -v node || true)"
if [ -z "${node_bin}" ]; then
  node_bin="/vercel/runtimes/node24/bin/node"
fi

if [ -f /tmp/orca-recipe.json ] && "${node_bin}" -e 'JSON.parse(require("node:fs").readFileSync("/tmp/orca-recipe.json","utf8"))' >/dev/null 2>&1; then
  cat /tmp/orca-recipe.json
  exit 0
fi

rm -f /tmp/orca-recipe.json /tmp/orca-serve.log
setsid --fork /opt/orca-server/bin/orca-ide serve \
  --port "${ORCA_PORT}" \
  --project-root "${ORCA_PROJECT_ROOT}" \
  --pairing-address "${ORCA_PAIRING_ADDRESS}" \
  --recipe-json >/tmp/orca-recipe.json 2>/tmp/orca-serve.log </dev/null

for _ in $(seq 1 80); do
  if "${node_bin}" -e 'JSON.parse(require("node:fs").readFileSync("/tmp/orca-recipe.json","utf8"))' >/dev/null 2>&1; then
    cat /tmp/orca-recipe.json
    exit 0
  fi
  if ! pgrep -f '/opt/orca-server/bin/orca-ide serve' >/dev/null 2>&1; then
    cat /tmp/orca-serve.log >&2
    exit 1
  fi
  sleep 0.25
done

cat /tmp/orca-serve.log >&2
echo "orca-ide serve did not write recipe JSON in time" >&2
exit 1
