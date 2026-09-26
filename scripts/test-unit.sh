#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$terrable_root"

for terrable_fixture in api_gateway http_api; do
  if ! cmp -s .terraform.lock.hcl "tests/integration/floci/$terrable_fixture/.terraform.lock.hcl"; then
    echo "The root and $terrable_fixture provider lock files must match." >&2
    exit 1
  fi
done

./scripts/terraform.sh init -backend=false -lockfile=readonly -test-directory=tests/unit
./scripts/terraform.sh fmt -check -recursive
./scripts/terraform.sh validate
./scripts/terraform.sh test -test-directory=tests/unit

# Verify the narrow Floci drift guard and plan the opt-in AWS consumer fixtures
# without AWS credentials. Reuse the providers installed above; no second download.
if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine=docker
else
  terrable_engine=podman
fi
terrable_readonly_volume="$terrable_root:/workspace:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then terrable_readonly_volume="$terrable_readonly_volume,Z"; fi
"$terrable_engine" run --rm --volume "$terrable_readonly_volume" --workdir /workspace \
  docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
  --test tests/unit/floci_authorizer_plan.test.mjs tests/unit/floci_rest_paths_plan.test.mjs tests/unit/floci_runner.test.mjs
for terrable_fixture in authorizers http_paths rest_paths; do
  "$terrable_engine" run --rm --volume "$terrable_readonly_volume" \
    --env CHECKPOINT_DISABLE=1 --env TF_PLUGIN_CACHE_DIR=/workspace/.terraform/providers \
    --workdir "/workspace/tests/integration/aws/$terrable_fixture" --entrypoint /bin/sh \
    "docker.io/hashicorp/terraform:$(tr -d '[:space:]' < "$terrable_root/.terraform-version")" -ec '
      export TF_DATA_DIR=$(mktemp -d)
      terraform init -backend=false -lockfile=readonly
      terraform test -test-directory=tests
    '
done
