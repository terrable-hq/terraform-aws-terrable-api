#!/usr/bin/env bash

set -euo pipefail
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

# Fail before starting anything if the containerized runner has not been implemented.
if [[ ! -f "$terrable_root/scripts/bruno.sh" ]]; then
  echo "Missing containerized Bruno runner: scripts/bruno.sh" >&2
  exit 1
fi

if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine=docker
else
  terrable_engine=podman
fi

terrable_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_network="terrable-bruno-test-$$"
terrable_server="terrable-bruno-server-$$"
terrable_temp_base=/tmp
if [[ "$(uname -s)" == Darwin ]]; then
  terrable_temp_base=/private/tmp
fi
terrable_test_dir="$(mktemp -d "$terrable_temp_base/terrable-bruno.XXXXXX")"
terrable_test_dir="$(cd "$terrable_test_dir" && pwd -P)"
terrable_source_volume="$terrable_root/tests/integration/bruno:/fixture:ro"
if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_source_volume="$terrable_source_volume,Z"
fi

cleanup() {
  local result=$?
  "$terrable_engine" rm --force --volumes "$terrable_server" >/dev/null 2>&1 || true
  "$terrable_engine" network rm "$terrable_network" >/dev/null 2>&1 || true
  case "$terrable_test_dir" in
    */terrable-bruno.*) rm -r -- "$terrable_test_dir" ;;
  esac
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"$terrable_engine" network create "$terrable_network" >/dev/null
"$terrable_engine" run --detach --name "$terrable_server" \
  --network "$terrable_network" --network-alias echo \
  --volume "$terrable_source_volume" --entrypoint node \
  "$terrable_image" /fixture/echo-server.cjs >/dev/null

terrable_ready=false
for terrable_attempt in {1..30}; do
  if "$terrable_engine" exec "$terrable_server" test -f /tmp/ready; then
    terrable_ready=true
    break
  fi
  sleep 1
done
if [[ "$terrable_ready" != true ]]; then
  "$terrable_engine" logs "$terrable_server" >&2
  exit 1
fi

run_collection() {
  local case_name="$1"
  shift
  TERRABLE_CONTAINER_ENGINE="$terrable_engine" \
  TERRABLE_BRUNO_NETWORK="$terrable_network" \
  TERRABLE_BRUNO_REPORT_DIR="$terrable_test_dir/$case_name" \
    bash "$terrable_root/scripts/bruno.sh" "$@"
}

run_collection initial http://echo:8080/
test -s "$terrable_test_dir/initial/results.xml"
terrable_requests="$("$terrable_engine" logs "$terrable_server")"
for terrable_request in \
  '{"method":"GET","path":"/","body":""}' \
  '{"method":"POST","path":"/","body":"payload"}' \
  '{"method":"PUT","path":"/","body":"payload"}'; do
  if [[ "$terrable_requests" != *"$terrable_request"* ]]; then
    echo "The stored collection did not send the expected request: $terrable_request" >&2
    exit 1
  fi
done

run_collection updated http://echo:8080/updated updated
for terrable_fault in wrong-body wrong-status; do
  # A failed Bruno run is the expected outcome here. Keep its verbose FAIL table
  # for diagnostics only, so successful runner tests do not look like CI failures.
  terrable_fault_log="$terrable_test_dir/$terrable_fault.log"
  if run_collection "$terrable_fault" "http://echo:8080/$terrable_fault" bundled >"$terrable_fault_log" 2>&1; then
    cat "$terrable_fault_log" >&2
    echo "Bruno accepted $terrable_fault; its assertions must fail the suite." >&2
    exit 1
  fi
  if [[ ! -s "$terrable_test_dir/$terrable_fault/results.xml" ]]; then
    cat "$terrable_fault_log" >&2
    echo "Bruno failed without producing the expected $terrable_fault report." >&2
    exit 1
  fi
  echo "PASS: Bruno correctly rejected $terrable_fault."
done

echo "PASS: stored Bruno requests, endpoint/prefix overrides, JUnit reports, and rejection of wrong bodies/statuses."
