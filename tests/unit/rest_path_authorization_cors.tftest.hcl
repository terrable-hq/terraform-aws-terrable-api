mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id               = "rest-api"
      root_resource_id = "root-resource"
      execution_arn    = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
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
}

mock_provider "packager" {}

variables {
  api_name       = "rest-path-authorization-cors"
  api_gateway_v1 = {}
  authorizers = {
    Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_customers" } }
    Staff     = { lambda = { source = "./Staff.ts" } }
  }
  cors = {
    allow_origins     = ["https://app.example"]
    allow_methods     = ["GET", "POST", "DELETE", "OPTIONS"]
    allow_headers     = ["authorization", "content-type"]
    expose_headers    = ["x-request-id"]
    allow_credentials = true
    max_age           = 7200
  }
  handlers = {
    Root       = { source = "./Root.ts", http = { GET = "/" } }
    Collection = { source = "./Collection.ts", http = { GET = "/threads" } }
    Messages   = { source = "./Messages.ts", http = { GET = "/threads/{id}/messages" } }
    Files      = { source = "./Files.ts", http = { ANY = "/files/{proxy+}" } }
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

run "preserves_authorization_on_named_rest_paths" {
  command = apply

  assert {
    condition = (
      aws_api_gateway_method.routes["GET /threads/{}"].authorization == "COGNITO_USER_POOLS" &&
      aws_api_gateway_method.routes["GET /threads/{}"].authorizer_id == aws_api_gateway_authorizer.cognito["Customers"].id &&
      toset(aws_api_gateway_method.routes["GET /threads/{}"].authorization_scopes) == toset(["threads/read"]) &&
      aws_api_gateway_method.routes["POST /threads/{}"].authorizer_id == aws_api_gateway_authorizer.cognito["Customers"].id &&
      toset(aws_api_gateway_method.routes["POST /threads/{}"].authorization_scopes) == toset(["threads/write"]) &&
      toset(aws_api_gateway_method.routes["PUT /threads/{}"].authorization_scopes) == toset(["threads/read"])
    )
    error_message = "Named REST paths must preserve Cognito inheritance, route scope overrides, and scopes when explicitly retaining the same authorizer."
  }

  assert {
    condition = (
      aws_api_gateway_method.routes["DELETE /threads/{}"].authorization == "CUSTOM" &&
      aws_api_gateway_method.routes["DELETE /threads/{}"].authorizer_id == aws_api_gateway_authorizer.lambda["Staff"].id &&
      length(local.http_routes["DELETE /threads/{id}"].scopes) == 0 &&
      aws_api_gateway_authorizer.lambda["Staff"].authorizer_result_ttl_in_seconds == 0 &&
      aws_api_gateway_method.routes["HEAD /threads/{}"].authorization == "NONE" &&
      aws_api_gateway_method.routes["HEAD /threads/{}"].authorizer_id == null &&
      length(local.http_routes["HEAD /threads/{id}"].scopes) == 0 &&
      aws_api_gateway_method.routes["PATCH /threads/{}"].authorization == "COGNITO_USER_POOLS" &&
      aws_api_gateway_method.routes["PATCH /threads/{}"].authorizer_id == aws_api_gateway_authorizer.cognito["Customers"].id &&
      length(local.http_routes["PATCH /threads/{id}"].scopes) == 0
    )
    error_message = "Changing authorizers must clear inherited scopes, explicit null must make a route public, and null scopes must preserve inherited authorization."
  }

  assert {
    condition = alltrue([
      for key, method in aws_api_gateway_method.routes :
      method.resource_id == aws_api_gateway_resource.path_level_2["/threads/{}"].id
      if endswith(key, " /threads/{}")
    ])
    error_message = "All differently authorized methods on one named path must attach to the same REST resource."
  }
}

run "creates_public_preflight_once_per_routed_path" {
  command = apply

  assert {
    condition = (
      toset(keys(aws_api_gateway_method.nested_cors_preflight)) == toset(["/threads", "/threads/{}", "/threads/{}/messages", "/files/{}"]) &&
      toset(keys(aws_api_gateway_integration.nested_cors_preflight)) == toset(["/threads", "/threads/{}", "/threads/{}/messages", "/files/{}"]) &&
      toset(keys(aws_api_gateway_method_response.nested_cors_preflight)) == toset(["/threads", "/threads/{}", "/threads/{}/messages", "/files/{}"]) &&
      toset(keys(aws_api_gateway_integration_response.nested_cors_preflight)) == toset(["/threads", "/threads/{}", "/threads/{}/messages", "/files/{}"]) &&
      aws_api_gateway_method.cors_preflight[0].resource_id == "root-resource" &&
      aws_api_gateway_method.cors_preflight[0].http_method == "OPTIONS" &&
      aws_api_gateway_method.cors_preflight[0].authorization == "NONE" &&
      aws_api_gateway_integration.cors_preflight[0].resource_id == "root-resource"
    )
    error_message = "Each routed non-root path needs exactly one preflight, while root preflight retains its original resource and address."
  }

  assert {
    condition = alltrue([
      for key, method in aws_api_gateway_method.nested_cors_preflight : (
        method.http_method == "OPTIONS" && method.authorization == "NONE" && method.authorizer_id == null &&
        aws_api_gateway_integration.nested_cors_preflight[key].resource_id == method.resource_id &&
        aws_api_gateway_method_response.nested_cors_preflight[key].resource_id == method.resource_id &&
        aws_api_gateway_integration_response.nested_cors_preflight[key].resource_id == method.resource_id &&
        aws_api_gateway_integration.nested_cors_preflight[key].type == "MOCK" &&
        aws_api_gateway_integration.nested_cors_preflight[key].passthrough_behavior == "NEVER" &&
        jsondecode(aws_api_gateway_integration.nested_cors_preflight[key].request_templates["application/json"]).statusCode == 200 &&
        aws_api_gateway_method_response.nested_cors_preflight[key].status_code == "200" &&
        aws_api_gateway_integration_response.nested_cors_preflight[key].status_code == "200"
      )
    ])
    error_message = "Protected, public, and greedy paths must all expose unauthenticated mock OPTIONS responses on their own REST resources."
  }

  assert {
    condition = alltrue([
      for response in values(aws_api_gateway_integration_response.nested_cors_preflight) : response.response_parameters == tomap({
        "method.response.header.Access-Control-Allow-Credentials" = "'true'"
        "method.response.header.Access-Control-Allow-Headers"     = "'authorization,content-type'"
        "method.response.header.Access-Control-Allow-Methods"     = "'GET,POST,DELETE,OPTIONS'"
        "method.response.header.Access-Control-Allow-Origin"      = "'https://app.example'"
        "method.response.header.Access-Control-Expose-Headers"    = "'x-request-id'"
        "method.response.header.Access-Control-Max-Age"           = "'7200'"
      })
      ]) && alltrue([
      for response in values(aws_api_gateway_method_response.nested_cors_preflight) : response.response_parameters == tomap({
        "method.response.header.Access-Control-Allow-Credentials" = true
        "method.response.header.Access-Control-Allow-Headers"     = true
        "method.response.header.Access-Control-Allow-Methods"     = true
        "method.response.header.Access-Control-Allow-Origin"      = true
        "method.response.header.Access-Control-Expose-Headers"    = true
        "method.response.header.Access-Control-Max-Age"           = true
      })
    ])
    error_message = "Every nested mock response must declare and return the complete configured CORS policy."
  }
}

run "omitting_cors_leaves_no_managed_preflight" {
  command = apply
  variables { cors = null }

  assert {
    condition = (
      length(aws_api_gateway_method.nested_cors_preflight) == 0 &&
      length(aws_api_gateway_method_response.nested_cors_preflight) == 0 &&
      length(aws_api_gateway_integration.nested_cors_preflight) == 0 &&
      length(aws_api_gateway_integration_response.nested_cors_preflight) == 0 &&
      length(aws_api_gateway_method.cors_preflight) == 0
    )
    error_message = "Removing CORS must remove nested preflight resources as well as the existing root preflight."
  }
}

run "allows_handler_owned_nested_options_without_cors" {
  command = apply
  variables {
    cors     = null
    handlers = { Preflight = { source = "./Preflight.ts", http = { options = "/threads/{id}" } } }
  }

  assert {
    condition = (
      aws_api_gateway_method.routes["OPTIONS /threads/{}"].resource_id == aws_api_gateway_resource.path_level_2["/threads/{}"].id &&
      aws_api_gateway_integration.routes["OPTIONS /threads/{}"].type == "AWS_PROXY" &&
      length(aws_api_gateway_method.nested_cors_preflight) == 0
    )
    error_message = "An explicit nested OPTIONS route must invoke its Lambda when managed CORS is omitted."
  }
}

run "rejects_handler_owned_nested_options_with_managed_cors" {
  command = plan
  variables {
    handlers = { Preflight = { source = "./Preflight.ts", http = { options = "/threads/{id}" } } }
  }
  expect_failures = [var.cors]
}
