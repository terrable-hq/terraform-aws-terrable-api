#!/usr/bin/env bash
# Sourced by test-floci.sh; deployed assertions use the independent AWS CLI.
verify_authorizers() {
  local auth_id description actual expected root_id policy
  if [[ "$terrable_scenario" == authorizers-v2 ]]; then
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
  else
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
  fi
  policy="$(run_aws lambda get-policy --function-name terrable-floci-authorizers-authorizer-Request --endpoint-url http://floci:4566 --query Policy --output text)"
  [[ "$policy" == *"$terrable_api_id/authorizers/$auth_id"* && "$policy" == *"apigateway.amazonaws.com"* ]] || { echo "Missing authorizer-scoped permission" >&2; return 1; }
  echo "PASS: independently inspected authorizers, route binding, Cognito configuration and invocation permission."
}
