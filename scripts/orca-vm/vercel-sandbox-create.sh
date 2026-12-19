#!/usr/bin/env bash
# Boots one workspace from the authenticated snapshot and prints recipe JSON.
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib.sh"
require_billing_target

snapshot_id="$(json_value snapshotId)"
if [ -z "${snapshot_id}" ]; then
  echo "snapshotId is empty. Build the base snapshot, then the Codex auth snapshot, before creating a workspace." >&2
  exit 1
fi

port="$(env_value ORCA_VERCEL_PORT port)"
timeout="$(env_value ORCA_VERCEL_TIMEOUT timeout)"
repo_url="$(env_value ORCA_REPO_URL repoUrl)"
repo_ref="$(env_value ORCA_REPO_REF repoRef "${ORCA_REPO_REF:-}")"
project_root="$(env_value ORCA_VERCEL_PROJECT_ROOT projectRoot)"
root="$(repo_root)"
instance_id="${ORCA_VM_INSTANCE_ID:-}"
if [ -z "${instance_id}" ]; then
  echo "ORCA_VM_INSTANCE_ID is required so destroy can find a sandbox that never returned JSON." >&2
  exit 1
fi
case "${instance_id}" in
  *[!A-Za-z0-9._-]*)
    echo "ORCA_VM_INSTANCE_ID has characters that cannot be used as a filename" >&2
    exit 1
    ;;
esac

instance_dir="${root}/scripts/orca-vm/instances"
instance_file="${instance_dir}/${instance_id}"
mkdir -p "${instance_dir}"

sandbox_id=""
public_url=""
if [ -f "${instance_file}" ]; then
  sandbox_id="$(node -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    process.stdout.write(data.sandboxId || "");
  ' "${instance_file}")"
  public_url="$(node -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    process.stdout.write(data.publicUrl || "");
  ' "${instance_file}")"
fi

cleanup_on_error() {
  local status=$?
  trap - EXIT
  if [ "${status}" -ne 0 ] && [ -n "${sandbox_id}" ]; then
    vercel sandbox stop "${sandbox_id}" ${vercel_args[@]+"${vercel_args[@]}"} >&2 || \
      echo "Sandbox cleanup failed for ${sandbox_id}" >&2
    rm -f "${instance_file}"
  fi
  exit "${status}"
}
trap cleanup_on_error EXIT

if [ -n "${sandbox_id}" ]; then
  stderr_file="$(mktemp)"
  if vercel sandbox exec "${sandbox_id}" ${vercel_args[@]+"${vercel_args[@]}"} -- true >"${stderr_file}" 2>&1 \
    && [ -n "${public_url}" ]; then
    echo "Reusing sandbox ${sandbox_id}." >&2
  else
    cat "${stderr_file}" >&2
    echo "Recorded sandbox ${sandbox_id} cannot be reused; stopping it and creating another." >&2
    vercel sandbox stop "${sandbox_id}" ${vercel_args[@]+"${vercel_args[@]}"} >&2 || \
      echo "Could not stop ${sandbox_id}; remove it in the Vercel dashboard if it is still billed." >&2
    rm -f "${instance_file}"
    sandbox_id=""
    public_url=""
  fi
fi

if [ -z "${sandbox_id}" ]; then
  stdout_file="$(mktemp)"
  stderr_file="$(mktemp)"
  token="$(git_token)"
  create_env=()
  if [ -n "${token}" ]; then
    export GH_TOKEN="${token}"
    create_env=(--env GH_TOKEN)
  fi
  if ! vercel sandbox create \
    --snapshot "${snapshot_id}" \
    --timeout "${timeout}" \
    --publish-port "${port}" \
    ${create_env[@]+"${create_env[@]}"} \
    ${vercel_args[@]+"${vercel_args[@]}"} \
    >"${stdout_file}" 2>"${stderr_file}"; then
    cat "${stderr_file}" >&2
    exit 1
  fi
  cat "${stderr_file}" >&2
  sandbox_id="$(parse_marked_id sbx <"${stdout_file}")" || {
    echo "Sandbox id missing from create output" >&2
    exit 1
  }
  public_url="$(parse_published_url "${port}" <"${stderr_file}")" || {
    echo "No published URL for port ${port}" >&2
    exit 1
  }
  node -e '
    const fs = require("node:fs");
    fs.writeFileSync(process.argv[1], JSON.stringify({
      sandboxId: process.argv[2],
      publicUrl: process.argv[3]
    }) + "\n");
  ' "${instance_file}" "${sandbox_id}" "${public_url}"
fi

if [ -z "${public_url}" ]; then
  echo "Published URL is missing for sandbox ${sandbox_id}" >&2
  exit 1
fi
pairing_ws="${public_url/https:\/\//wss://}"

token="$(git_token)"
env_args=(
  --env "ORCA_PROJECT_ROOT=${project_root}"
  --env "ORCA_REPO_URL=${repo_url}"
  --env "ORCA_REPO_REF=${repo_ref}"
)
if [ -n "${ORCA_REPO_REF_HEAD:-}" ]; then
  env_args+=(--env "ORCA_REPO_REF_HEAD=${ORCA_REPO_REF_HEAD}")
fi
if [ -n "${token}" ]; then
  export GH_TOKEN="${token}"
  env_args+=(--env GH_TOKEN)
fi

copy_into_sandbox "${sandbox_id}" "${root}/scripts/orca-vm/remote/sync-repo.sh" /tmp/sync-repo.sh
vercel sandbox exec "${sandbox_id}" \
  ${env_args[@]+"${env_args[@]}"} \
  ${vercel_args[@]+"${vercel_args[@]}"} \
  -- bash /tmp/sync-repo.sh >&2

copy_into_sandbox "${sandbox_id}" "${root}/scripts/orca-vm/remote/serve.sh" /tmp/serve.sh
recipe_file="$(mktemp)"
serve_err="$(mktemp)"
if ! vercel sandbox exec "${sandbox_id}" \
  --env "ORCA_PORT=${port}" \
  --env "ORCA_PROJECT_ROOT=${project_root}" \
  --env "ORCA_PAIRING_ADDRESS=${pairing_ws}" \
  ${vercel_args[@]+"${vercel_args[@]}"} \
  -- bash /tmp/serve.sh >"${recipe_file}" 2>"${serve_err}"; then
  cat "${serve_err}" >&2
  exit 1
fi
cat "${serve_err}" >&2

node -e '
  const fs = require("node:fs");
  const recipe = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (!recipe.pairingCode || !recipe.projectRoot || !String(recipe.projectRoot).startsWith("/")) {
    console.error("orca-ide serve JSON is missing pairingCode or an absolute projectRoot");
    process.exit(1);
  }
  const output = {
    ...recipe,
    schemaVersion: 1,
    userData: {
      ...(recipe.userData || {}),
      provider: "vercel-sandbox",
      resourceId: process.argv[2],
      snapshotId: process.argv[3]
    }
  };
  process.stdout.write(JSON.stringify(output) + "\n");
' "${recipe_file}" "${sandbox_id}" "${snapshot_id}"

trap - EXIT
