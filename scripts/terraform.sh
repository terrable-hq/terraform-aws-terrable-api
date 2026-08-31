#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine="docker"
elif command -v podman >/dev/null 2>&1; then
  terrable_engine="podman"
else
  echo "Terraform is not installed and neither Docker nor Podman is available." >&2
  exit 1
fi

terrable_engine_name="$(basename "$terrable_engine")"

terrable_terraform_version="$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_terraform_image="docker.io/hashicorp/terraform:${terrable_terraform_version}"
terrable_volume="$terrable_root:/workspace"
terrable_identity_args=()

if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_root:/workspace:Z"
fi

if [[ "$terrable_engine_name" == "podman" ]]; then
  terrable_identity_args+=(--userns=keep-id)
elif [[ "$terrable_engine_name" == "docker" && "$(uname -s)" == "Linux" ]]; then
  terrable_identity_args+=(--user "$(id -u):$(id -g)")
fi

# macOS Bash 3.2 + nounset needs a guarded expansion for the empty Docker array.
exec "$terrable_engine" run --rm \
  ${terrable_identity_args[@]+"${terrable_identity_args[@]}"} \
  --env CHECKPOINT_DISABLE=1 \
  --volume "$terrable_volume" \
  --workdir /workspace \
  "$terrable_terraform_image" \
  "$@"
