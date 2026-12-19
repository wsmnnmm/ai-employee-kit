#!/usr/bin/env bash
# Shared readers for the Vercel Sandbox recipe. Stdout of create/destroy/snapshot
# scripts is reserved for their final JSON; this file only prints when asked.

repo_root() {
  if [ -n "${ORCA_REPO_PATH:-}" ] && [ -d "${ORCA_REPO_PATH}" ]; then
    (cd "${ORCA_REPO_PATH}" && pwd)
    return
  fi
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  (cd "${here}/../.." && pwd)
}

state_file() {
  printf '%s\n' "$(repo_root)/scripts/orca-vm/vercel-sandbox-state.json"
}

json_value() {
  node -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const value = data[process.argv[2]];
    if (value === undefined || value === null) process.exit(0);
    process.stdout.write(String(value));
  ' "$(state_file)" "$1"
}

env_value() {
  local name="$1"
  local key="$2"
  local fallback="${3-}"
  local from_env="${!name-}"
  if [ -n "${from_env}" ]; then
    printf '%s' "${from_env}"
    return
  fi
  local from_state
  from_state="$(json_value "${key}")"
  if [ -n "${from_state}" ]; then
    printf '%s' "${from_state}"
    return
  fi
  printf '%s' "${fallback}"
}

merge_state() {
  node -e '
    const fs = require("node:fs");
    const file = process.argv[1];
    const data = JSON.parse(fs.readFileSync(file, "utf8"));
    const pairs = process.argv.slice(2);
    for (let i = 0; i < pairs.length; i += 2) {
      const key = pairs[i];
      const raw = pairs[i + 1];
      data[key] = (key === "port" || key === "vcpus") && /^-?\d+$/.test(raw) ? Number(raw) : raw;
    }
    fs.writeFileSync(file, JSON.stringify(data, null, 2) + "\n");
  ' "$(state_file)" "$@"
}

print_state() {
  node -e '
    const fs = require("node:fs");
    process.stdout.write(fs.readFileSync(process.argv[1], "utf8"));
  ' "$(state_file)"
}

# This CLI identifies sandboxes by sbx_ ids. It has no --name flag (Vercel CLI 51.8.0).
require_billing_target() {
  vercel_args=()
  local scope project
  scope="$(env_value ORCA_VERCEL_SCOPE scope)"
  project="$(env_value ORCA_VERCEL_PROJECT project)"
  if [ -z "${scope}" ] || [ -z "${project}" ]; then
    echo "Set scope and project before creating a sandbox. Export ORCA_VERCEL_SCOPE and ORCA_VERCEL_PROJECT, or fill scripts/orca-vm/vercel-sandbox-state.json. This script will not pick a team or project." >&2
    exit 1
  fi
  vercel_args=(--scope "${scope}" --project "${project}")
}

parse_marked_id() {
  local kind="$1"
  node -e '
    const fs = require("node:fs");
    const kind = process.argv[1];
    const text = fs.readFileSync(0, "utf8").replace(/\u001b\[[0-9;]*m/g, "");
    const re = kind === "snap" ? /snap_[A-Za-z0-9]+/g : /sbx_[A-Za-z0-9]+/g;
    const found = text.match(re);
    if (!found) process.exit(1);
    process.stdout.write(found[found.length - 1]);
  ' "${kind}"
}

parse_published_url() {
  local port="$1"
  node -e '
    const fs = require("node:fs");
    const port = process.argv[1];
    const text = fs.readFileSync(0, "utf8").replace(/\u001b\[[0-9;]*m/g, "");
    const line = text.split(/\r?\n/).find((entry) => entry.includes(port) && entry.includes("vercel.run"));
    const match = (line || text).match(/https:\/\/[^\s]+vercel\.run/);
    if (!match) process.exit(1);
    process.stdout.write(match[0]);
  ' "${port}"
}

git_token() {
  if [ -n "${GH_TOKEN:-}" ]; then
    printf '%s' "${GH_TOKEN}"
    return
  fi
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    printf '%s' "${GITHUB_TOKEN}"
    return
  fi
  if command -v gh >/dev/null 2>&1; then
    gh auth token 2>/dev/null || true
  fi
}

copy_into_sandbox() {
  local sandbox_id="$1"
  local local_path="$2"
  local remote_path="$3"
  vercel sandbox copy "${local_path}" "${sandbox_id}:${remote_path}" ${vercel_args[@]+"${vercel_args[@]}"} >&2
}
