#!/usr/bin/env bash
# Paid. Builds the base image: tools, public clone, no Codex login, no orca serve.
# Run from a desktop terminal after `vercel login` and after scope/project are set.
# Prints the updated state JSON on stdout.
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib.sh"
require_billing_target

port="$(env_value ORCA_VERCEL_PORT port)"
timeout="$(env_value ORCA_VERCEL_TIMEOUT timeout)"
vcpus="$(env_value ORCA_VERCEL_VCPUS vcpus)"
runtime="$(env_value ORCA_VERCEL_RUNTIME runtime node24)"
repo_url="$(env_value ORCA_REPO_URL repoUrl)"
repo_ref="$(env_value ORCA_REPO_REF repoRef)"
project_root="$(env_value ORCA_VERCEL_PROJECT_ROOT projectRoot)"
root="$(repo_root)"
sandbox_id=""

cleanup_snapshot() {
  local status=$?
  trap - EXIT
  if [ -n "${sandbox_id}" ]; then
    if ! vercel sandbox stop "${sandbox_id}" ${vercel_args[@]+"${vercel_args[@]}"} >&2; then
      echo "Sandbox cleanup failed for ${sandbox_id}; inspect and remove it before continuing" >&2
      status=1
    fi
  fi
  exit "${status}"
}
trap cleanup_snapshot EXIT

stdout_file="$(mktemp)"
stderr_file="$(mktemp)"
if ! vercel sandbox create \
  --runtime "${runtime}" \
  --timeout "${timeout}" \
  --vcpus "${vcpus}" \
  --publish-port "${port}" \
  ${vercel_args[@]+"${vercel_args[@]}"} \
  >"${stdout_file}" 2>"${stderr_file}"; then
  cat "${stderr_file}" >&2
  exit 1
fi
cat "${stderr_file}" >&2
sandbox_id="$(parse_marked_id sbx <"${stdout_file}")" || {
  echo "Sandbox id missing from create output" >&2
  cat "${stdout_file}" >&2
  exit 1
}

token="$(git_token)"
env_args=()
if [ -n "${token}" ]; then
  export GH_TOKEN="${token}"
  env_args=(--env GH_TOKEN)
fi

copy_into_sandbox "${sandbox_id}" "${root}/scripts/orca-vm/remote/install-base.sh" /tmp/install-base.sh
vercel sandbox exec "${sandbox_id}" --sudo \
  --env ORCA_PROJECT_ROOT="${project_root}" \
  --env ORCA_REPO_URL="${repo_url}" \
  --env ORCA_REPO_REF="${repo_ref}" \
  ${env_args[@]+"${env_args[@]}"} \
  ${vercel_args[@]+"${vercel_args[@]}"} \
  -- bash /tmp/install-base.sh >&2

unset GH_TOKEN token
snap_log="$(mktemp)"
if ! vercel sandbox snapshot "${sandbox_id}" --stop \
  --expiration "$(env_value ORCA_VERCEL_SNAPSHOT_EXPIRATION snapshotExpiration 30d)" \
  ${vercel_args[@]+"${vercel_args[@]}"} >"${snap_log}" 2>&1; then
  cat "${snap_log}" >&2
  exit 1
fi
cat "${snap_log}" >&2
snapshot_id="$(parse_marked_id snap <"${snap_log}")" || {
  echo "Snapshot id missing" >&2
  exit 1
}

# snapshot --stop already stopped the build sandbox.
sandbox_id=""
trap - EXIT

merge_state snapshotId "${snapshot_id}" authSourceSnapshotId "" authSandboxId ""
print_state
