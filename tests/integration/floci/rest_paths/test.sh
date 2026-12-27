#!/usr/bin/env bash
configure_rest_paths() {
  fixture_test=test_rest_paths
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

test_rest_paths() {
  assert_rest_api terrable-floci-rest-paths REGIONAL
  verify_rest_paths initial
  record_phase rest_paths_control_plane
  run_rest_requests Initial
  record_phase rest_paths_http

  terrable_environment_args=(--env TF_VAR_updated=true)
  run_terraform apply -auto-approve -input=false -no-color
  verify_rest_paths updated
  run_rest_requests Updated
  record_phase rest_paths_update

  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase rest_paths_drift_check
}

run_rest_requests() {
  local phase="$1" folder
  for folder in Core "$phase" 'CORS Headers' 'Unsupported Method' 'Parameter Shape/Core' "Parameter Shape/$phase"; do
    run_bruno "REST Routing/$folder" 403 "$phase/$folder"
  done
  if [[ "$phase" == Updated ]]; then
    run_bruno "REST Routing/Parameter Names" 403 "$phase/Parameter Names"
  fi
}
