#!/usr/bin/env bash

set -euo pipefail
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine=docker
else
  terrable_engine=podman
fi

# Reuse the existing Bruno image's Node runtime; no extra image or host tools.
terrable_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_volume="$terrable_root/tests/integration/floci:/tests:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_volume,Z"
fi
exec "$terrable_engine" run --rm --network none --volume "$terrable_volume" \
  --entrypoint node "$terrable_image" --test /tests/check-plan.test.cjs
