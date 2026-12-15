#!/usr/bin/env bash
# Sourced by the shared runner. Each configure function selects one test sequence.
configure_regional_api() {
  terrable_endpoint_type=REGIONAL
  configure_rest_api
}

configure_edge_api() {
  terrable_endpoint_type=EDGE
  configure_rest_api
}

configure_rest_api() {
  terrable_fixture_args=(--env TF_VAR_endpoint_type="$terrable_endpoint_type")
  fixture_prepare=prepare_api_sources
  fixture_test=test_rest_api
}

configure_rest_cors() {
  configure_regional_api
  terrable_fixture_args+=(--env TF_VAR_cors_enabled=true)
  fixture_prepare=prepare_cors_sources
  fixture_test=test_rest_cors
  fixture_prepare_destroy=prepare_cors_destroy
}

prepare_api_sources() {
  mkdir "$terrable_state_dir/src"
  cp "$terrable_root/tests/integration/floci/api_gateway/src/"*.ts "$terrable_state_dir/src/"
}

prepare_cors_sources() {
  prepare_api_sources
  cp "$terrable_root/tests/integration/floci/api_gateway/src/CorsEcho.ts" "$terrable_state_dir/src/Echo.ts"
}

test_api_source_update() {
  run_bruno "API Requests" bundled
  record_phase initial_http
  local update="${1:-$terrable_root/tests/integration/floci/api_gateway/updated-message.ts}"
  cp "$update" "$terrable_state_dir/src/message.${update##*.}"
  run_terraform apply -auto-approve -input=false -no-color
  record_phase source_update
  run_bruno "API Requests" updated
  record_phase updated_http
}

test_rest_api() {
  assert_rest_api terrable-floci-v1-test "$terrable_endpoint_type"
  record_phase control_plane
  test_api_source_update
}

test_rest_cors() {
  assert_rest_api terrable-floci-v1-test REGIONAL
  record_phase control_plane
  run_bruno "API Requests" bundled
  run_bruno "CORS V1" bundled cors
  record_phase initial_http
}

prepare_cors_destroy() {
  # Floci 1.7.0 cannot delete these preflight children directly. Forget only
  # records still present (also safe after a partial apply), then delete the API.
  local resources resource
  local addresses=()
  resources="$(run_terraform state list)" || return 1
  while IFS= read -r resource; do
    case "$resource" in
      'module.subject_v1.aws_api_gateway_integration_response.cors_preflight[0]'|'module.subject_v1.aws_api_gateway_method_response.cors_preflight[0]') addresses+=("$resource") ;;
    esac
  done <<< "$resources"
  if [[ ${#addresses[@]} -gt 0 ]]; then
    run_terraform state rm -backup=/state/cors-teardown.backup "${addresses[@]}"
  fi
}
