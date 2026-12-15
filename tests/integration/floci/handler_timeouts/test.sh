#!/usr/bin/env bash
configure_timeouts() {
  fixture_prepare=prepare_timeout_sources
  fixture_test=test_timeouts
}

prepare_timeout_sources() {
  mkdir "$terrable_state_dir/src"
  cp "$terrable_root/tests/integration/floci/handler_timeouts/Slow.ts" "$terrable_state_dir/src/"
}

assert_function_settings() {
  local function_name="$1" expected_timeout="$2" expected_runtime="$3" config timeout runtime

  config="$(run_aws lambda get-function-configuration \
    --function-name "$function_name" \
    --endpoint-url http://floci:4566 \
    --query '[Timeout,Runtime]' \
    --output text)"

  read -r timeout runtime <<< "$config"
  if [[ "$timeout" != "$expected_timeout" || "$runtime" != "$expected_runtime" ]]; then
    echo "Unexpected settings for $function_name: $config, expected $expected_timeout and $expected_runtime." >&2
    return 1
  fi
}

test_timeouts() {
  local override global logs
  assert_http_api terrable-floci-timeout-test
  record_phase control_plane
  override="$(run_terraform output -raw override_function_name)"
  global="$(run_terraform output -raw global_function_name)"
  assert_function_settings "$override" 2 nodejs22.x
  assert_function_settings "$global" 3 nodejs24.x
  record_phase function_timeouts

  # The timeout collection proves both slow handlers fail at the HTTP boundary.
  run_bruno "Handler Timeouts" "" timeout
  # Floci 2.7 reports HTTP 500 for a function timeout. Distinguish a timeout
  # from other invocation errors using this deployment's own emulator logs.
  logs="$("$terrable_engine" logs "$terrable_floci_container" 2>&1)"
  if [[ "$logs" != *"Function $override timed out after 2s"* ||
        "$logs" != *"Function $global timed out after 3s"* ]]; then
    echo "Missing runtime timeout evidence for $override or $global" >&2
    return 1
  fi
  record_phase timeout_http
}

