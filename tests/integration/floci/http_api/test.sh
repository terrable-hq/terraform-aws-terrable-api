#!/usr/bin/env bash
# Reuse the ordinary API source-update checks with the V2 event handler.
source "$terrable_root/tests/integration/floci/api_gateway/test.sh"

configure_http_api() {
  fixture_prepare=prepare_http_sources
  fixture_test=test_http_api
}

prepare_http_sources() {
  prepare_api_sources
  cp "$terrable_root/tests/integration/floci/http_api/Echo.ts" "$terrable_state_dir/src/Echo.ts"
}

verify_http_routing() {
  local handler
  run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" \
    --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/routing-routes.json"
  run_aws apigatewayv2 get-integrations --api-id "$terrable_api_id" \
    --endpoint-url http://floci:4566 --output json > "$terrable_state_dir/routing-integrations.json"
  for handler in TestHandler Threads Thread Message Latest Files Any Explicit; do
    run_aws lambda get-policy --function-name "terrable-floci-test-$handler" \
      --endpoint-url http://floci:4566 --query Policy --output text \
      > "$terrable_state_dir/routing-policy-$handler.json"
  done
  "$terrable_engine" run --rm --volume "$terrable_volume" --volume "$terrable_state_volume" \
    docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
    /workspace/tests/integration/floci/http_api/check-routing.mjs /state "$terrable_api_id"
}

test_http_api() {
  assert_http_api terrable-floci-test
  terrable_cors_description="$(
    run_aws \
      apigatewayv2 get-api \
      --api-id "$terrable_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[join(`,`,CorsConfiguration.AllowOrigins),join(`,`,sort(CorsConfiguration.AllowMethods)),join(`,`,sort(CorsConfiguration.AllowHeaders)),join(`,`,CorsConfiguration.ExposeHeaders),CorsConfiguration.MaxAge,CorsConfiguration.AllowCredentials]' \
      --output text
  )"
  read -r terrable_cors_origins terrable_cors_methods terrable_cors_headers terrable_cors_exposed terrable_cors_max_age terrable_cors_credentials <<< "$terrable_cors_description"
  if [[ "$terrable_cors_origins" != "https://app.example" ||
    "$terrable_cors_methods" != "GET,OPTIONS,POST,PUT" ||
    "$terrable_cors_headers" != "content-type,x-request-id" ||
    "$terrable_cors_exposed" != "x-request-id" ||
    "$terrable_cors_max_age" != "7200" ||
    "$terrable_cors_credentials" != "True" ]]; then
    echo "Unexpected V2 CORS configuration: $terrable_cors_description" >&2
    exit 1
  fi

  verify_http_routing
  record_phase control_plane
  # Floci 1.7.0 selects ANY before an explicit method on the same templated
  # path. Keep the native assertion in HTTP Routing/Method Precedence for AWS;
  # the independent checks above still verify both deployed route bindings.
  run_bruno "HTTP Routing/Core" "" routing
  record_phase routing_http
  test_api_source_update
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase routing_drift_check
}
