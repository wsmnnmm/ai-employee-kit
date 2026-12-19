#!/usr/bin/env bash
# Stops the sandbox named by the lifecycle payload, or by the instance file
# written before create returns. This CLI has stop, not suspend/resume.
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib.sh"
require_billing_target

payload="$(cat)"
read_field() {
  node -e '
    const data = JSON.parse(process.argv[1]);
    const path = process.argv[2].split(".");
    let value = data;
    for (const key of path) value = value == null ? undefined : value[key];
    if (value === undefined || value === null) process.exit(0);
    process.stdout.write(String(value));
  ' "${payload}" "$1"
}

resource_id="$(read_field recipeResult.userData.resourceId)"
instance_id="$(read_field instanceId)"
root="$(repo_root)"
instance_file=""
if [ -n "${instance_id}" ]; then
  case "${instance_id}" in
    *[!A-Za-z0-9._-]*)
      echo "instanceId has characters that cannot be used as a filename" >&2
      exit 1
      ;;
  esac
  instance_file="${root}/scripts/orca-vm/instances/${instance_id}"
fi

if [ -z "${resource_id}" ] && [ -n "${instance_file}" ] && [ -f "${instance_file}" ]; then
  resource_id="$(node -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    process.stdout.write(data.sandboxId || "");
  ' "${instance_file}")"
fi

if [ -z "${resource_id}" ]; then
  echo "No sandbox id in the lifecycle payload or the instance record" >&2
  exit 1
fi
case "${resource_id}" in
  sbx_[A-Za-z0-9]*) ;;
  *)
    echo "Refusing to stop an id that is not a Vercel sandbox id" >&2
    exit 1
    ;;
esac

vercel sandbox stop "${resource_id}" ${vercel_args[@]+"${vercel_args[@]}"} >&2
if [ -n "${instance_file}" ]; then
  rm -f "${instance_file}"
fi
