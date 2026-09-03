mock_provider "aws" {
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "http-api"
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:http-api"
    }
  }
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
}

mock_provider "packager" {}

variables {
  api_name = "terrable-cors-test"
  handlers = {
    Echo = {
      source = "./src/Echo.ts"
      http   = { GET = "/" }
    }
  }
}

run "configures_native_v2_cors" {
  command = apply

  variables {
    cors = {
      allow_origins     = ["https://app.example", "https://admin.example"]
      allow_methods     = ["GET", "POST", "OPTIONS"]
      allow_headers     = ["authorization", "content-type"]
      expose_headers    = ["x-request-id"]
      allow_credentials = true
      max_age           = 7200
    }
  }

  assert {
    condition = (
      length(aws_apigatewayv2_api.this[0].cors_configuration) == 1 &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_origins == toset(["https://app.example", "https://admin.example"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_methods == toset(["GET", "POST", "OPTIONS"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_headers == toset(["authorization", "content-type"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].expose_headers == toset(["x-request-id"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_credentials &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].max_age == 7200
    )
    error_message = "V2 HTTP APIs must pass the complete CORS policy to API Gateway's native configuration."
  }

  assert {
    condition = (
      length(aws_api_gateway_method.cors_preflight) == 0 &&
      length(aws_api_gateway_integration.cors_preflight) == 0
    )
    error_message = "V2 native CORS must not create V1 preflight resources."
  }
}

run "applies_cors_defaults" {
  command = apply

  variables {
    cors = {
      allow_origins = ["*"]
    }
  }

  assert {
    condition = (
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_origins == toset(["*"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_methods == toset(["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]) &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].allow_headers == toset(["Content-Type", "X-Amz-Date", "Authorization", "X-Api-Key", "X-Amz-Security-Token"]) &&
      length(aws_apigatewayv2_api.this[0].cors_configuration[0].expose_headers) == 0 &&
      !aws_apigatewayv2_api.this[0].cors_configuration[0].allow_credentials &&
      aws_apigatewayv2_api.this[0].cors_configuration[0].max_age == 3600
    )
    error_message = "A minimal CORS policy must apply the documented methods, headers, credentials, exposure, and cache defaults."
  }
}

run "configures_v1_preflight_cors" {
  command = apply

  variables {
    api_gateway_v1 = {}
    cors = {
      allow_origins     = ["https://app.example"]
      allow_methods     = ["GET", "POST", "OPTIONS"]
      allow_headers     = ["authorization", "content-type"]
      expose_headers    = ["x-request-id"]
      allow_credentials = true
      max_age           = 7200
    }
  }

  assert {
    condition = (
      length(aws_apigatewayv2_api.this) == 0 &&
      aws_api_gateway_method.cors_preflight[0].rest_api_id == "rest-api" &&
      aws_api_gateway_method.cors_preflight[0].resource_id == "root-resource" &&
      aws_api_gateway_method.cors_preflight[0].http_method == "OPTIONS" &&
      aws_api_gateway_method.cors_preflight[0].authorization == "NONE" &&
      aws_api_gateway_integration.cors_preflight[0].type == "MOCK" &&
      jsondecode(aws_api_gateway_integration.cors_preflight[0].request_templates["application/json"]).statusCode == 200
    )
    error_message = "V1 REST APIs must create an unauthenticated root OPTIONS method with a mock 200 integration."
  }

  assert {
    condition = aws_api_gateway_method_response.cors_preflight[0].response_parameters == tomap({
      "method.response.header.Access-Control-Allow-Credentials" = true
      "method.response.header.Access-Control-Allow-Headers"     = true
      "method.response.header.Access-Control-Allow-Methods"     = true
      "method.response.header.Access-Control-Allow-Origin"      = true
      "method.response.header.Access-Control-Expose-Headers"    = true
      "method.response.header.Access-Control-Max-Age"           = true
    })
    error_message = "The V1 preflight method response must declare every configured CORS header."
  }

  assert {
    condition = aws_api_gateway_integration_response.cors_preflight[0].response_parameters == tomap({
      "method.response.header.Access-Control-Allow-Credentials" = "'true'"
      "method.response.header.Access-Control-Allow-Headers"     = "'authorization,content-type'"
      "method.response.header.Access-Control-Allow-Methods"     = "'GET,POST,OPTIONS'"
      "method.response.header.Access-Control-Allow-Origin"      = "'https://app.example'"
      "method.response.header.Access-Control-Expose-Headers"    = "'x-request-id'"
      "method.response.header.Access-Control-Max-Age"           = "'7200'"
    })
    error_message = "The V1 mock integration must return the complete configured CORS policy."
  }
}

run "preserves_v2_behavior_without_cors" {
  command = apply

  assert {
    condition = (
      length(aws_apigatewayv2_api.this[0].cors_configuration) == 0 &&
      length(aws_api_gateway_method.cors_preflight) == 0
    )
    error_message = "Omitting CORS must preserve an unconfigured V2 API without V1 preflight resources."
  }
}

run "preserves_v1_behavior_without_cors" {
  command = apply

  variables {
    api_gateway_v1 = {}
  }

  assert {
    condition = (
      length(aws_api_gateway_method.cors_preflight) == 0 &&
      length(aws_api_gateway_method_response.cors_preflight) == 0 &&
      length(aws_api_gateway_integration.cors_preflight) == 0 &&
      length(aws_api_gateway_integration_response.cors_preflight) == 0
    )
    error_message = "Omitting CORS must preserve a V1 API without managed preflight resources."
  }
}

run "allows_v2_options_routes_with_native_cors" {
  command = apply

  variables {
    cors = {
      allow_origins = ["https://app.example"]
    }
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { OPTIONS = "/" }
      }
    }
  }

  assert {
    condition     = aws_apigatewayv2_route.routes["OPTIONS /"].route_key == "OPTIONS /"
    error_message = "V2 native CORS must remain compatible with an explicitly configured OPTIONS route."
  }
}

run "rejects_handler_owned_options_with_managed_cors" {
  command = plan

  variables {
    api_gateway_v1 = {}
    cors = {
      allow_origins = ["https://app.example"]
    }
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { OPTIONS = "/" }
      }
    }
  }

  expect_failures = [var.cors]
}

run "rejects_multiple_static_v1_origins" {
  command = plan

  variables {
    api_gateway_v1 = {}
    cors = {
      allow_origins = ["https://app.example", "https://admin.example"]
    }
  }

  expect_failures = [var.cors]
}

run "rejects_credentials_with_a_wildcard_origin" {
  command = plan

  variables {
    cors = {
      allow_origins     = ["*"]
      allow_credentials = true
    }
  }

  expect_failures = [var.cors]
}
