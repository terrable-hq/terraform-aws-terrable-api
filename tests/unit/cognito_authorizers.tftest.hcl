mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/handler"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/handler"
    }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "http-api"
      api_endpoint  = "https://http-api.execute-api.us-east-1.amazonaws.com"
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:http-api"
    }
  }
}

mock_provider "packager" {}



variables {
  api_name = "cognito-test"
  authorizers = {
    Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:123456789012:userpool/eu-west-2_customers", client_ids = ["web"] } }
  }
  handlers = {
    Account = { source = "./Account.ts", authorizer = "Customers", scopes = ["account/read"], http = { GET = "/", POST = "/", HEAD = { path = "/", authorizer = null } } }
  }
}
run "protects_v2_routes_with_reusable_cognito_jwt" {
  command = apply
  assert {
    condition     = aws_apigatewayv2_route.routes["GET /"].authorization_type == "JWT" && aws_apigatewayv2_route.routes["HEAD /"].authorization_type == "NONE"
    error_message = "Cognito routes must use JWT authorization while explicit public overrides stay public."
  }
  assert {
    condition     = aws_apigatewayv2_route.routes["GET /"].authorizer_id != null && aws_apigatewayv2_route.routes["GET /"].authorizer_id == aws_apigatewayv2_route.routes["POST /"].authorizer_id && toset(aws_apigatewayv2_route.routes["GET /"].authorization_scopes) == toset(["account/read"])
    error_message = "Routes must share the named authorizer and receive their scopes."
  }
}
run "protects_v1_methods_and_fingerprints_authorization" {
  command = apply
  variables {
    api_gateway_v1 = {}
    authorizers    = { Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:123456789012:userpool/eu-west-2_customers" } } }
  }
  assert {
    condition     = aws_api_gateway_method.routes["GET /"].authorization == "COGNITO_USER_POOLS" && aws_api_gateway_method.routes["HEAD /"].authorization == "NONE" && toset(aws_api_gateway_method.routes["GET /"].authorization_scopes) == toset(["account/read"])
    error_message = "REST methods must use Cognito authorization and resolved scopes."
  }
}
run "rejects_v1_client_ids" {
  command = plan
  variables { api_gateway_v1 = {} }
  expect_failures = [var.authorizers]
}
run "rejects_empty_v2_audiences" {
  command = plan
  variables { authorizers = { Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:123456789012:userpool/eu-west-2_customers" } } } }
  expect_failures = [var.authorizers]
}
run "rejects_mixed_authorizer_definitions" {
  command = plan
  variables { authorizers = { Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:123456789012:userpool/eu-west-2_customers", client_ids = ["web"] }, lambda = { source = "./Auth.ts" } } } }
  expect_failures = [var.authorizers]
}
run "derives_pool_issuer_and_supports_custom_identity" {
  command = apply
  variables { authorizers = { Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:123456789012:userpool/eu-west-2_customers", client_ids = ["web"], identity_source = "$request.header.X-Token" } } } }
  assert {
    condition     = aws_apigatewayv2_authorizer.cognito["Customers"].jwt_configuration[0].issuer == "https://cognito-idp.eu-west-2.amazonaws.com/eu-west-2_customers" && toset(aws_apigatewayv2_authorizer.cognito["Customers"].jwt_configuration[0].audience) == toset(["web"]) && aws_apigatewayv2_authorizer.cognito["Customers"].identity_sources == toset(["$request.header.X-Token"])
    error_message = "JWT resources must derive the correct issuer and preserve client IDs and custom identity source."
  }
}
run "rejects_null_sibling_definitions" {
  command = plan
  variables {
    handlers    = {}
    authorizers = { A = { cognito = null, lambda = { source = "./Auth.ts" } } }
  }
  expect_failures = [var.authorizers]
}
