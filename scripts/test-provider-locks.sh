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
  echo "Provider lock checks require Docker or Podman." >&2
  exit 1
fi

terrable_fixture_locks=(
  "tests/integration/floci/sqs/.terraform.lock.hcl"
  "tests/integration/floci/sqs_failures/.terraform.lock.hcl"
  "tests/integration/floci/workers/.terraform.lock.hcl"
  "tests/integration/aws/authorizers/.terraform.lock.hcl"
  "tests/integration/aws/http_paths/.terraform.lock.hcl"
  "tests/integration/aws/rest_paths/.terraform.lock.hcl"
  "tests/integration/floci/authorizers/.terraform.lock.hcl"
  "tests/integration/aws/acm/.terraform.lock.hcl"
  "tests/integration/aws/custom_domain/.terraform.lock.hcl"
  "tests/integration/floci/api_gateway/.terraform.lock.hcl"
  "tests/integration/floci/handler_timeouts/.terraform.lock.hcl"
  "tests/integration/floci/http_api/.terraform.lock.hcl"
  "tests/integration/floci/resource_groups/.terraform.lock.hcl"
  "tests/integration/floci/rest_paths/.terraform.lock.hcl"
  "tests/integration/floci/schedules/.terraform.lock.hcl"
  "tests/integration/floci/iam_policies/.terraform.lock.hcl"
)
for terrable_fixture_lock in "${terrable_fixture_locks[@]}"; do
  if ! cmp -s "$terrable_root/.terraform.lock.hcl" "$terrable_root/$terrable_fixture_lock"; then
    echo "The root and $terrable_fixture_lock provider lock files must match." >&2
    exit 1
  fi
done

terrable_terraform_version="$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_volume="$terrable_root:/workspace:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_root:/workspace:ro,Z"
fi

# Verify signed packages for both container architectures without running foreign
# binaries or changing the checkout. ZIP hashes alone cannot validate the unpacked
# providers after a read-only init on a different architecture.
exec "$terrable_engine" run --rm \
  --env CHECKPOINT_DISABLE=1 \
  --volume "$terrable_volume" \
  --entrypoint /bin/sh \
  "docker.io/hashicorp/terraform:${terrable_terraform_version}" -ec '
    lock_check_dir=$(mktemp -d)
    cp /workspace/versions.tf /workspace/.terraform.lock.hcl "$lock_check_dir/"
    cd "$lock_check_dir"
    terraform providers lock -platform=linux_amd64 -platform=linux_arm64
    if ! cmp -s /workspace/.terraform.lock.hcl .terraform.lock.hcl; then
      echo "Provider locks are incomplete for Linux AMD64/ARM64. Regenerate all lock files; see README.md." >&2
      diff -u /workspace/.terraform.lock.hcl .terraform.lock.hcl || true
      exit 1
    fi
    echo "PASS: provider locks cover Linux AMD64 and ARM64 without changes."
  '
