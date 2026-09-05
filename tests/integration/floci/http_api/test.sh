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

  record_phase control_plane
  test_api_source_update
}

