#!/usr/bin/env bash
set -euo pipefail
case "${1:-preparation}" in
  preparation) terrable_test=prepare-images.test.cjs ;;
  scenarios) terrable_test=scenarios.test.cjs ;;
  *) echo "Unknown harness suite: $1" >&2; exit 2 ;;
esac
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
terrable_engine="${TERRABLE_CONTAINER_ENGINE:-docker}"
if [[ -z "${TERRABLE_CONTAINER_ENGINE:-}" ]] && ! command -v docker >/dev/null 2>&1; then
  terrable_engine=podman
fi
terrable_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
if [[ "$terrable_test" == scenarios.test.cjs ]]; then
  # Bruno's Alpine image lacks Bash. This upstream image includes both Bash and
  # Node, so the lifecycle orchestration tests need no host runtime or image build.
  terrable_image="docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5"
fi
terrable_volume="$terrable_root:/workspace:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_volume,Z"
fi
# The tests use a fake engine, never a Docker socket or network.
exec "$terrable_engine" run --rm --network none --volume "$terrable_volume" \
  --entrypoint node "$terrable_image" --test "/workspace/tests/integration/floci/$terrable_test"
