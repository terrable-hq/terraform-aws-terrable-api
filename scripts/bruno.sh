#!/usr/bin/env bash

set -euo pipefail
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <api-endpoint> [expected-prefix]" >&2
  exit 2
fi
case "$1" in
  http://*|https://*) ;;
  *) echo "The API endpoint must be an HTTP(S) URL." >&2; exit 2 ;;
esac

if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine=docker
elif command -v podman >/dev/null 2>&1; then
  terrable_engine=podman
else
  echo "The Bruno runner requires Docker or Podman, not a host Bruno installation." >&2
  exit 1
fi

terrable_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_folder="${TERRABLE_BRUNO_FOLDER:-API Gateway V1}"
terrable_report_dir="${TERRABLE_BRUNO_REPORT_DIR:-$terrable_root/.terrable/test-results/bruno}"
mkdir -p "$terrable_report_dir"
terrable_report_dir="$(cd "$terrable_report_dir" && pwd -P)"
terrable_collection_volume="$terrable_root/Terrable Testing:/bruno:ro"
terrable_report_volume="$terrable_report_dir:/reports"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_collection_volume="$terrable_collection_volume,Z"
  terrable_report_volume="$terrable_report_volume:Z"
fi

terrable_args=(run --rm)
if [[ "$(basename "$terrable_engine")" == podman ]]; then
  terrable_args+=(--userns=keep-id)
elif [[ "$(uname -s)" == Linux ]]; then
  terrable_args+=(--user "$(id -u):$(id -g)")
fi
if [[ -n "${TERRABLE_BRUNO_NETWORK:-}" ]]; then
  terrable_args+=(--network "$TERRABLE_BRUNO_NETWORK")
fi
terrable_args+=(
  --volume "$terrable_collection_volume" --volume "$terrable_report_volume"
  --workdir /bruno "$terrable_image"
  run "$terrable_folder" -r --env Test
  --env-var "base_url=$1"
  --sandbox safe --bail --noproxy --disable-cookies
  --reporter-junit /reports/results.xml
)
if [[ $# == 2 ]]; then
  terrable_args+=(--env-var "expected_prefix=$2")
fi

# Keep the collection read-only; the container's exit code is the test's exit code.
exec "$terrable_engine" "${terrable_args[@]}"
