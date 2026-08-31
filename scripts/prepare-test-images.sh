#!/bin/sh
# Fetch independent tool images concurrently; preserve Docker's usual reuse of
# locally present images. Callers supply the same pinned refs used by the tests.
set -eu
terrable_engine="${TERRABLE_CONTAINER_ENGINE:-docker}"
terrable_pull_pids=""
trap 'for pid in $terrable_pull_pids; do kill "$pid" 2>/dev/null || true; done; wait; exit 130' INT TERM

for terrable_image in "$@"; do
  if ! "$terrable_engine" image inspect "$terrable_image" >/dev/null 2>&1; then
    "$terrable_engine" pull "$terrable_image" &
    terrable_pull_pids="$terrable_pull_pids $!"
  fi
done

# A bare `wait` loses failures from earlier children. Check every exit status,
# and reap all pulls before returning, even if one registry request fails.
terrable_pull_status=0
for terrable_pid in $terrable_pull_pids; do
  if ! wait "$terrable_pid"; then
    terrable_pull_status=1
  fi
done
exit "$terrable_pull_status"
