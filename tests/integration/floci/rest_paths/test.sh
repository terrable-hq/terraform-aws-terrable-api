#!/usr/bin/env bash
configure_rest_paths() {
  fixture_test=test_rest_paths
  fixture_prepare_destroy=prepare_rest_paths_destroy
}

rest_paths_node() {
  "$terrable_engine" run --rm --volume "$terrable_volume" --volume "$terrable_state_volume" \
    docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
    "/workspace/tests/integration/floci/rest_paths/$1" "${@:2}"
}

verify_rest_paths() {
  local phase="$1" index method resource_id handler
  run_aws apigateway get-resources --rest-api-id "$terrable_api_id" --embed methods \
    --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-resources.json"
  run_aws apigateway get-stage --rest-api-id "$terrable_api_id" --stage-name default \
    --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-stage.json"
  rest_paths_node check-routing.mjs collect /state "$phase" "$terrable_api_id"
  while IFS=$'\t' read -r index method resource_id; do
    run_aws apigateway get-method --rest-api-id "$terrable_api_id" --resource-id "$resource_id" --http-method "$method" \
      --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-method-$index.json"
    run_aws apigateway get-integration --rest-api-id "$terrable_api_id" --resource-id "$resource_id" --http-method "$method" \
      --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-integration-$index.json"
    if [[ "$method" == OPTIONS ]]; then
      run_aws apigateway get-method-response --rest-api-id "$terrable_api_id" --resource-id "$resource_id" --http-method OPTIONS --status-code 200 \
        --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-method-response-$index.json"
      run_aws apigateway get-integration-response --rest-api-id "$terrable_api_id" --resource-id "$resource_id" --http-method OPTIONS --status-code 200 \
        --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/$phase-integration-response-$index.json"
    fi
  done < "$terrable_state_dir/request-checks.tsv"
  for handler in Root Threads Thread Message Latest Files Any Explicit Mutable Rename; do
    run_aws lambda get-policy --function-name "terrable-floci-rest-paths-$handler" \
      --endpoint-url http://floci:4566 --query Policy --output text > "$terrable_state_dir/$phase-policy-$handler.json"
  done
  rest_paths_node check-routing.mjs verify /state "$phase" "$terrable_api_id"
}

forget_rest_cors_responses() {
  local removed_path="${1:-}" resources resource
  local addresses=()
  resources="$(run_terraform state list)" || return 1
  while IFS= read -r resource; do
    case "$resource" in
      module.subject.aws_api_gateway_integration_response.*cors_preflight*|module.subject.aws_api_gateway_method_response.*cors_preflight*)
        if [[ -z "$removed_path" || "$resource" == *"$removed_path"* ]]; then addresses+=("$resource"); fi
        ;;
    esac
  done <<< "$resources"
  if [[ ${#addresses[@]} -gt 0 ]]; then
    run_terraform state rm -backup=/state/rest-paths-cors-teardown.backup "${addresses[@]}"
  fi
}

prepare_rest_paths_destroy() {
  # Floci 1.7.0 cannot delete response children. Parent resource/API deletion
  # removes them; retain all other state and use ordinary Terraform destruction.
  forget_rest_cors_responses
}

test_rest_paths() {
  assert_rest_api terrable-floci-rest-paths REGIONAL
  verify_rest_paths initial
  record_phase rest_paths_control_plane
  # Floci injects a synthetic proxy parameter and fails to extract greedy
  # values. Core still asserts named values and selected resources/handlers;
  # exact counts and greedy values remain in native Parameter Shape requests.
  run_bruno "REST Routing/Core" 404 routing
  run_bruno "REST Routing/Unsupported Method" 405 unsupported-method
  run_bruno "REST Routing/Initial" 404 initial
  record_phase rest_paths_http

  # Forget only Floci's undeletable children belonging to the removed path.
  # Actual resource removal is still verified through AWS CLI/HTTP. Renamed
  # resources retain their IDs and CORS response children.
  forget_rest_cors_responses '/threads/{}/obsolete'
  terrable_environment_args=(--env TF_VAR_updated=true)
  # The initial CLI/HTTP checks establish this disposable fixture's state.
  # Floci loses CORS maps on read and lacks UpdateMethodResponse; avoid a
  # refresh-induced repair while applying the actual route change. The final
  # plan below refreshes everything and rejects unrecognized drift.
  run_terraform apply -refresh=false -auto-approve -input=false -no-color
  verify_rest_paths updated
  run_bruno "REST Routing/Core" 404 updated-routing
  run_bruno "REST Routing/Unsupported Method" 405 updated-unsupported-method
  run_bruno "REST Routing/Updated" 404 updated
  record_phase rest_paths_update

  run_terraform plan -input=false -no-color -out=/state/rest-paths.tfplan
  run_terraform show -json /state/rest-paths.tfplan > "$terrable_state_dir/rest-paths-plan.json"
  rest_paths_node check-plan.mjs /state/rest-paths-plan.json
  record_phase rest_paths_drift_check
}
