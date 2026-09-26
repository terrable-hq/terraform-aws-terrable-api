mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/handler"
    }
  }
  mock_resource "aws_api_gateway_stage" {
    defaults = {
      invoke_url = "https://rest-api-123.execute-api.us-east-1.amazonaws.com/default"
    }
  }
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id               = "rest-api-123"
      root_resource_id = "root-resource-123"
      execution_arn    = "arn:aws:execute-api:us-east-1:123456789012:rest-api-123"
    }
  }
}

mock_provider "packager" {}

variables {
  api_name = "terrable-v1-test"

  api_gateway_v1 = {}

  handlers = {
    TestHandler = {
      source = "./src/Echo.ts"
      http = {
        GET  = "/"
        POST = "/"
        PUT  = "/"
      }
    }
  }
}

run "plans_a_v1_rest_api" {
  command = plan

  assert {
    condition     = aws_api_gateway_rest_api.this[0].name == "terrable-v1-test"
    error_message = "API Gateway V1 must use api_name for the REST API name."
  }

  assert {
    condition     = length(aws_apigatewayv2_api.this) == 0
    error_message = "Selecting API Gateway V1 must not also create a V2 HTTP API."
  }
}

run "plans_each_root_method" {
  command = apply

  assert {
    condition     = aws_api_gateway_method.routes["GET /"].http_method == "GET"
    error_message = "The GET / handler route must create a GET API Gateway method."
  }

  assert {
    condition     = aws_api_gateway_method.routes["POST /"].http_method == "POST"
    error_message = "The POST / handler route must create a POST API Gateway method."
  }

  assert {
    condition     = aws_api_gateway_method.routes["PUT /"].http_method == "PUT"
    error_message = "The PUT / handler route must create a PUT API Gateway method."
  }

  assert {
    condition = alltrue([
      for route in aws_api_gateway_method.routes :
      route.resource_id == aws_api_gateway_rest_api.this[0].root_resource_id && route.authorization == "NONE"
    ])
    error_message = "Root handler routes must be unauthenticated methods on the REST API root resource."
  }
}

run "exposes_the_v1_api_identity" {
  command = apply

  assert {
    condition     = output.api_id == "rest-api-123"
    error_message = "The module must expose the selected V1 REST API ID."
  }

  assert {
    condition     = output.api_endpoint == "https://rest-api-123.execute-api.us-east-1.amazonaws.com/default"
    error_message = "A V1 REST API with handler routes must expose its deployed stage endpoint."
  }

  assert {
    condition     = output.execution_arn == "arn:aws:execute-api:us-east-1:123456789012:rest-api-123"
    error_message = "The module must expose the selected V1 REST API execution ARN."
  }
}

run "rejects_unsupported_v1_methods" {
  command = plan

  variables {
    handlers = {
      TestHandler = {
        source = "./src/Echo.ts"
        http = {
          TRACE = "/"
        }
      }
    }
  }

  expect_failures = [var.handlers]
}

run "accepts_non_root_v1_paths" {
  command = plan

  variables {
    handlers = {
      TestHandler = {
        source = "./src/Echo.ts"
        http = {
          GET = "/nested"
        }
      }
    }
  }

  assert {
    condition     = aws_api_gateway_method.routes["GET /nested"].http_method == "GET"
    error_message = "REST APIs must accept non-root paths."
  }
}
