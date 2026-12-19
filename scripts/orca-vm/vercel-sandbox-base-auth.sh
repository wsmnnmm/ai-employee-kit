#!/usr/bin/env bash
# Paid, then interactive.
#   ./scripts/orca-vm/vercel-sandbox-base-auth.sh
#     boots from the base snapshot and prints the Codex device-login command.
#   ./scripts/orca-vm/vercel-sandbox-base-auth.sh --finish
#     verifies Codex, snapshots, and replaces state.snapshotId.
# There is no TTY here, so the login itself runs in your terminal.
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib.sh"
require_billing_target

port="$(env_value ORCA_VERCEL_PORT port)"
timeout="$(env_value ORCA_VERCEL_TIMEOUT timeout)"
mode="${1:-start}"

if [ "${mode}" = "--finish" ]; then
  auth_sandbox_id="$(json_value authSandboxId)"
  source_snapshot_id="$(json_value snapshotId)"
  if [ -z "${auth_sandbox_id}" ] || [ -z "${source_snapshot_id}" ]; then
    echo "No auth sandbox is waiting. Run vercel-sandbox-base-auth.sh first." >&2
    exit 1
  fi

  verdict="$(vercel sandbox exec "${auth_sandbox_id}" \
    ${vercel_args[@]+"${vercel_args[@]}"} \
    -- bash -lc 'export PATH="/usr/local/bin:$PATH"; if codex login status >/dev/null 2>&1; then echo ORCA_AGENT_LOGGED_IN; else echo ORCA_AGENT_LOGGED_OUT; fi')"
  case "${verdict}" in
    *ORCA_AGENT_LOGGED_IN*) ;;
    *)
      echo "Codex is not logged in. Not snapshotting ${auth_sandbox_id}." >&2
      exit 1
      ;;
  esac

  snap_log="$(mktemp)"
  if ! vercel sandbox snapshot "${auth_sandbox_id}" --stop \
    --expiration "$(env_value ORCA_VERCEL_SNAPSHOT_EXPIRATION snapshotExpiration 30d)" \
    ${vercel_args[@]+"${vercel_args[@]}"} >"${snap_log}" 2>&1; then
    cat "${snap_log}" >&2
    exit 1
  fi
  cat "${snap_log}" >&2
  new_snapshot_id="$(parse_marked_id snap <"${snap_log}")" || {
    echo "Authenticated snapshot id missing" >&2
    exit 1
  }

  merge_state \
    snapshotId "${new_snapshot_id}" \
    authSourceSnapshotId "${source_snapshot_id}" \
    authSandboxId ""
  print_state
  exit 0
fi

if [ "${mode}" != "start" ]; then
  echo "Usage: $0 [--finish]" >&2
  exit 1
fi

source_snapshot_id="$(json_value snapshotId)"
if [ -z "${source_snapshot_id}" ]; then
  echo "snapshotId is empty. Run vercel-sandbox-base-snapshot.sh first." >&2
  exit 1
fi

stdout_file="$(mktemp)"
stderr_file="$(mktemp)"
sandbox_id=""
cleanup_auth() {
  local status=$?
  trap - EXIT
  if [ "${status}" -ne 0 ] && [ -n "${sandbox_id}" ]; then
    vercel sandbox stop "${sandbox_id}" ${vercel_args[@]+"${vercel_args[@]}"} >&2 || \
      echo "Sandbox cleanup failed for ${sandbox_id}; inspect and remove it before continuing" >&2
  fi
  exit "${status}"
}
trap cleanup_auth EXIT

if ! vercel sandbox create \
  --snapshot "${source_snapshot_id}" \
  --timeout "${timeout}" \
  --publish-port "${port}" \
  ${vercel_args[@]+"${vercel_args[@]}"} \
  >"${stdout_file}" 2>"${stderr_file}"; then
  cat "${stderr_file}" >&2
  exit 1
fi
cat "${stderr_file}" >&2
sandbox_id="$(parse_marked_id sbx <"${stdout_file}")" || {
  echo "Auth sandbox id missing" >&2
  exit 1
}

merge_state authSandboxId "${sandbox_id}"
trap - EXIT

echo "Codex is not signed in yet. In your own terminal, run:" >&2
printf 'vercel sandbox exec --interactive --tty %q' "${sandbox_id}" >&2
if [ "${#vercel_args[@]}" -gt 0 ]; then
  for arg in "${vercel_args[@]}"; do
    printf ' %q' "${arg}" >&2
  done
fi
printf ' -- bash -lc %q\n' 'export PATH="/usr/local/bin:$PATH"; codex login --device-auth' >&2
echo "When that finishes, run: ./scripts/orca-vm/vercel-sandbox-base-auth.sh --finish" >&2
print_state
