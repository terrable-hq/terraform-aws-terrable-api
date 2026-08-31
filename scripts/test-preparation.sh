#!/usr/bin/env bash
set -euo pipefail
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
terrable_engine="${TERRABLE_CONTAINER_ENGINE:-docker}"
if [[ -z "${TERRABLE_CONTAINER_ENGINE:-}" ]] && ! command -v docker >/dev/null 2>&1; then
  terrable_engine=podman
fi
terrable_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_volume="$terrable_root:/workspace:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_volume,Z"
fi
# Reuse Bruno's Node runtime; the tests use a fake engine, never a Docker socket.
exec "$terrable_engine" run --rm --network none --volume "$terrable_volume" \
  --entrypoint node "$terrable_image" --test /workspace/tests/integration/floci/prepare-images.test.cjs
