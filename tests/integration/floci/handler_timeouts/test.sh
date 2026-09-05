#!/usr/bin/env bash
configure_timeouts() {
  fixture_prepare=prepare_timeout_sources
  fixture_test=test_timeouts
}

prepare_timeout_sources() {
  mkdir "$terrable_state_dir/src"
  cp "$terrable_root/tests/integration/floci/handler_timeouts/Slow.ts" "$terrable_state_dir/src/"
}

assert_function_timeout() {
  local function_name="$1" expected_timeout="$2" actual_timeout

  actual_timeout="$(run_aws lambda get-function-configuration \
    --function-name "$function_name" \
    --endpoint-url http://floci:4566 \
    --query Timeout \
    --output text)"

  if [[ "$actual_timeout" != "$expected_timeout" ]]; then
    echo "Unexpected timeout for $function_name: $actual_timeout; expected $expected_timeout." >&2
    return 1
  fi
}

test_timeouts() {
  assert_http_api terrable-floci-timeout-test
  record_phase control_plane
  assert_function_timeout "$(run_terraform output -raw override_function_name)" 2
  assert_function_timeout "$(run_terraform output -raw global_function_name)" 3
  record_phase function_timeouts

  # The timeout collection proves both slow handlers fail at the HTTP boundary.
  run_bruno "Handler Timeouts" "" timeout
  record_phase timeout_http
}

