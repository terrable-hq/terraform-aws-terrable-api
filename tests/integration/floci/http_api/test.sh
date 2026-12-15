#!/usr/bin/env bash
# Reuse the ordinary API source-update checks with the V2 event handler.
source "$terrable_root/tests/integration/floci/api_gateway/test.sh"

configure_http_api() {
  expected_runtime=nodejs22.x
  expected_handler=index.echo
  fixture_prepare=prepare_http_sources
  fixture_test=test_http_api
}

configure_runtime_api() {
  language="${terrable_scenario%-http-api}"
  project="$terrable_root/tests/integration/floci/http_api/$language"
  fixture_prepare=prepare_runtime_sources
  fixture_test=test_http_api

  # Use the same deployed routes and requests for every toolchain.
  case "$language" in
    rust)   runtime_case src/main.rs provided.al2023 bootstrap src/message.rs ;;
    go)     runtime_case main.go provided.al2023 bootstrap message.go update/updated-message.go ;;
    python) runtime_case echo.py python3.13 echo.handler message.py ;;
    ruby)   runtime_case echo.rb ruby3.4 echo.handler message.rb ;;
    java)   runtime_case 'src/main/java/example/Echo.java >> example.Echo::handle' java21 example.Echo::handle src/main/java/example/Message.java ;;
    dotnet) runtime_case 'Echo.csproj >> Echo::Api.Echo::Handle' dotnet10 Echo::Api.Echo::Handle Message.cs ;;
  esac

  if [[ "$language" == python || "$language" == ruby ]]; then
    # Standalone scripts only need the stock Terraform image and their helper.
    terrable_fixture_args+=(--env "TF_VAR_root_include=[\"$message_path\"]")
  else
    terrable_build_image="$("$terrable_engine" build --quiet \
      --build-arg TERRAFORM_IMAGE="$terrable_terraform_image" "$project")"
    record_phase "${language}_builder"
  fi
}

runtime_case() {
  terrable_fixture_args=(--env "TF_VAR_root_source=./$language/$1")
  expected_runtime="$2"
  expected_handler="$3"
  message_path="$4"
  updated_message="$project/${5:-updated-message.${message_path##*.}}"
}

prepare_runtime_sources() {
  # Keep the writable project below path.root for project discovery (notably Maven).
  cp -R "$project" "$terrable_state_dir/src"
  terrable_fixture_args+=(--volume "$terrable_state_dir/src:/workspace/tests/integration/floci/http_api/$language")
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

assert_http_lambda() {
  local function_name="terrable-floci-test-$1" config runtime handler retention
  config="$(run_aws lambda get-function-configuration --function-name "$function_name" \
    --endpoint-url http://floci:4566 --query '[Runtime,Handler]' --output text)"
  read -r runtime handler <<< "$config"
  if [[ "$runtime" != "$2" || "$handler" != "$3" ]]; then
    echo "Unexpected Lambda $function_name: $config, expected $2 $3" >&2
    return 1
  fi
  retention="$(run_aws logs describe-log-groups --log-group-name-prefix "/aws/lambda/$function_name" \
    --endpoint-url http://floci:4566 --query "logGroups[?logGroupName=='/aws/lambda/$function_name'].retentionInDays" --output text)"
  if [[ "$retention" != 7 ]]; then
    echo "Expected 7 days retention for $function_name, got $retention" >&2
    return 1
  fi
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

  assert_http_lambda TestHandler "$expected_runtime" "$expected_handler"
  assert_http_lambda Threads nodejs22.x index.handler
  verify_http_routing
  record_phase control_plane
  # Floci 1.7.0 selects ANY before an explicit method on the same templated
  # path. Keep the native assertion in HTTP Routing/Method Precedence for AWS;
  # the independent checks above still verify both deployed route bindings.
  run_bruno "HTTP Routing/Core" "" routing
  record_phase routing_http
  test_api_source_update "${updated_message:-}" "${message_path:-}"
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase routing_drift_check
}
