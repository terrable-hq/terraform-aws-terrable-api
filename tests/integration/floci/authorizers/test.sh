#!/usr/bin/env bash
configure_rest_authorizers() {
  terrable_fixture_args=(--env TF_VAR_use_v1=true)
  fixture_test=test_rest_authorizers
  fixture_prepare_destroy=prepare_rest_authorizer_destroy
}

configure_http_authorizers() {
  fixture_test=test_http_authorizers
}

verify_staff_lambda() {
  local config
  config="$(run_aws lambda get-function-configuration --function-name terrable-floci-authorizers-authorizer-Staff \
    --endpoint-url http://floci:4566 --query '[Runtime,Handler]' --output text)"
  [[ "$config" == $'python3.13\tstaff.authorize' ]] || { echo "Unexpected Staff runtime and handler: $config" >&2; return 1; }
}

verify_http_authorizers() {
  local auth_id description actual expected
  auth_id="$(run_aws apigatewayv2 get-authorizers --api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'Items[?Name==`Request`].AuthorizerId | [0]' --output text)"
  description="$(run_aws apigatewayv2 get-authorizer --api-id "$terrable_api_id" --authorizer-id "$auth_id" --endpoint-url http://floci:4566 --query '[AuthorizerType,AuthorizerResultTtlInSeconds,AuthorizerPayloadFormatVersion,EnableSimpleResponses]' --output text)"
  expected=$'REQUEST\t0\t2.0\tTrue'
  [[ "$description" == "$expected" ]] || { echo "Unexpected HTTP authorizer: $description" >&2; return 1; }
  actual="$(run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'Items[?RouteKey==`GET /`].AuthorizerId | [0]' --output text)"
  [[ "$actual" == "$auth_id" ]] || return 1
  actual="$(run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'Items[?RouteKey==`HEAD /`].AuthorizationType | [0]' --output text)"
  [[ "$actual" == NONE ]] || { echo "HEAD must be configured public" >&2; return 1; }
  actual="$(run_aws apigatewayv2 get-authorizers --api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'Items[?Name==`Customers`].JwtConfiguration.[Issuer,Audience[0]] | [0]' --output text)"
  [[ "$actual" == $'https://cognito-idp.us-east-1.amazonaws.com/us-east-1_customers\tweb' ]] || { echo "Unexpected JWT configuration: $actual" >&2; return 1; }

  verify_authorizer_permission "$auth_id"
}

verify_rest_authorizers() {
  local auth_id description actual root_id
  auth_id="$(run_aws apigateway get-authorizers --rest-api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'items[?name==`Request`].id | [0]' --output text)"
  description="$(run_aws apigateway get-authorizer --rest-api-id "$terrable_api_id" --authorizer-id "$auth_id" --endpoint-url http://floci:4566 --query '[type,authorizerResultTtlInSeconds,identitySource]' --output text)"
  [[ "$description" == $'REQUEST\t0\tmethod.request.header.Authorization' ]] || { echo "Unexpected REST authorizer: $description" >&2; return 1; }
  root_id="$(run_aws apigateway get-resources --rest-api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'items[?path==`/`].id | [0]' --output text)"
  actual="$(run_aws apigateway get-method --rest-api-id "$terrable_api_id" --resource-id "$root_id" --http-method GET --endpoint-url http://floci:4566 --query authorizerId --output text)"
  [[ "$actual" == "$auth_id" ]] || return 1
  actual="$(run_aws apigateway get-method --rest-api-id "$terrable_api_id" --resource-id "$root_id" --http-method HEAD --endpoint-url http://floci:4566 --query authorizerId --output text)"
  [[ "$actual" == None ]] || { echo "HEAD must not have an authorizer binding" >&2; return 1; }
  actual="$(run_aws apigateway get-authorizers --rest-api-id "$terrable_api_id" --endpoint-url http://floci:4566 --query 'items[?name==`Customers`].[type,providerARNs[0]] | [0]' --output text)"
  [[ "$actual" == $'COGNITO_USER_POOLS\tarn:aws:cognito-idp:us-east-1:000000000000:userpool/us-east-1_customers' ]] || { echo "Unexpected Cognito configuration: $actual" >&2; return 1; }

  verify_authorizer_permission "$auth_id"
}

verify_authorizer_permission() {
  local auth_id="$1" policy
  policy="$(run_aws lambda get-policy --function-name terrable-floci-authorizers-authorizer-Request --endpoint-url http://floci:4566 --query Policy --output text)"
  [[ "$policy" == *"$terrable_api_id/authorizers/$auth_id"* && "$policy" == *"apigateway.amazonaws.com"* ]] || { echo "Missing authorizer-scoped permission" >&2; return 1; }
  echo "PASS: independently inspected authorizers, route binding, Cognito configuration and invocation permission."
}

test_authorizer_requests() {
  local missing_status="$1"
  run_bruno "Authorizers" "$missing_status" initial
  run_bruno "Authorizers Missing" "$missing_status" missing
  record_phase authorization_http
}

update_authorization() {
  terrable_environment_args=(--env TF_VAR_public_patch=true)
  run_terraform apply -auto-approve -input=false -no-color
  run_bruno "Authorizers" 200 updated
}

test_http_authorizers() {
  assert_http_api terrable-floci-authorizers
  verify_http_authorizers
  verify_staff_lambda
  record_phase control_plane
  test_authorizer_requests 401
  run_bruno "Authorizers JWT" "" jwt
  update_authorization
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase authorization_update_and_drift_check
}

test_rest_authorizers() {
  assert_rest_api terrable-floci-authorizers REGIONAL
  verify_rest_authorizers
  verify_staff_lambda
  record_phase control_plane
  # With caching disabled REST REQUEST evaluates absent headers. The fixture
  # returns a Deny policy (403); HTTP APIs instead prevalidate identity (401).
  test_authorizer_requests 403
  update_authorization
  run_terraform plan -input=false -no-color -out=/state/authorization.tfplan
  run_terraform show -json /state/authorization.tfplan > "$terrable_state_dir/authorization-plan.json"
  "$terrable_engine" run --rm --volume "$terrable_volume" --volume "$terrable_state_volume" \
    docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
    /workspace/tests/integration/floci/authorizers/check-plan.mjs /state/authorization-plan.json
  record_phase authorization_update_and_drift_check
}

prepare_rest_authorizer_destroy() {
  # Floci 1.7.0 lacks REST DeleteAuthorizer. Back up and relinquish these
  # disposable children before deleting their API and isolated emulator.
  local resources resource
  local addresses=()
  resources="$(run_terraform state list)" || return 1
  while IFS= read -r resource; do
    case "$resource" in
      module.subject.aws_api_gateway_authorizer.*) addresses+=("$resource") ;;
    esac
  done <<< "$resources"
  if [[ ${#addresses[@]} -gt 0 ]]; then
    run_terraform state rm -backup=/state/authorizer-teardown.backup "${addresses[@]}"
  fi
}
