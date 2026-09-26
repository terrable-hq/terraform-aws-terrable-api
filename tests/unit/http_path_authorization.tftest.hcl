mock_provider "aws" {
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
  api_name = "http-path-authorization"
  authorizers = {
    Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_customers", client_ids = ["web"] } }
    Staff     = { lambda = { source = "./Staff.ts" } }
  }
  handlers = {
    Thread = {
      source     = "./Thread.ts"
      authorizer = "Customers"
      scopes     = ["threads/read"]
      http = {
        GET    = "/threads/{id}"
        POST   = { path = "/threads/{id}", scopes = ["threads/write"] }
        DELETE = { path = "/threads/{id}", authorizer = "Staff" }
        HEAD   = { path = "/threads/{id}", authorizer = null }
        PUT    = { path = "/threads/{id}", authorizer = "Customers" }
        PATCH  = { path = "/threads/{id}", scopes = null }
      }
    }
  }
}

run "preserves_authorization_on_parameterized_http_routes" {
  command = apply

  assert {
    condition = (
      aws_apigatewayv2_route.routes["GET /threads/{id}"].authorization_type == "JWT" &&
      aws_apigatewayv2_route.routes["GET /threads/{id}"].authorizer_id == aws_apigatewayv2_authorizer.cognito["Customers"].id &&
      toset(aws_apigatewayv2_route.routes["GET /threads/{id}"].authorization_scopes) == toset(["threads/read"]) &&
      aws_apigatewayv2_route.routes["POST /threads/{id}"].authorizer_id == aws_apigatewayv2_authorizer.cognito["Customers"].id &&
      toset(aws_apigatewayv2_route.routes["POST /threads/{id}"].authorization_scopes) == toset(["threads/write"]) &&
      toset(aws_apigatewayv2_route.routes["PUT /threads/{id}"].authorization_scopes) == toset(["threads/read"])
    )
    error_message = "Parameterized routes must preserve inherited Cognito authorization, explicit scope overrides, and scope inheritance when the authorizer is unchanged."
  }

  assert {
    condition = (
      aws_apigatewayv2_route.routes["DELETE /threads/{id}"].authorization_type == "CUSTOM" &&
      aws_apigatewayv2_route.routes["DELETE /threads/{id}"].authorizer_id == aws_apigatewayv2_authorizer.lambda["Staff"].id &&
      length(local.http_routes["DELETE /threads/{id}"].scopes) == 0 &&
      aws_apigatewayv2_authorizer.lambda["Staff"].authorizer_result_ttl_in_seconds == 0
    )
    error_message = "A route-level Lambda authorizer must replace Cognito, discard its scopes, and remain uncached by default for parameter-dependent decisions."
  }

  assert {
    condition = (
      aws_apigatewayv2_route.routes["HEAD /threads/{id}"].authorization_type == "NONE" &&
      aws_apigatewayv2_route.routes["HEAD /threads/{id}"].authorizer_id == null &&
      length(local.http_routes["HEAD /threads/{id}"].scopes) == 0 &&
      aws_apigatewayv2_route.routes["PATCH /threads/{id}"].authorization_type == "JWT" &&
      aws_apigatewayv2_route.routes["PATCH /threads/{id}"].authorizer_id == aws_apigatewayv2_authorizer.cognito["Customers"].id &&
      length(local.http_routes["PATCH /threads/{id}"].scopes) == 0
    )
    error_message = "Explicit null authorization must make the parameterized route public, while null scopes must clear scopes without removing inherited authorization."
  }
}
