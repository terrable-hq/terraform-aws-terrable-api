mock_provider "aws" {
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "api-123"
      api_endpoint  = "https://api-123.execute-api.us-east-1.amazonaws.com"
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:api-123"
    }
  }
}

mock_provider "packager" {}

run "plans_an_http_api_gateway" {
  command = plan

  variables {
    api_name = "terrable-methodology-test"
  }

  assert {
    condition     = aws_apigatewayv2_api.this[0].name == "terrable-methodology-test"
    error_message = "The API Gateway name must come from api_name."
  }

  assert {
    condition     = aws_apigatewayv2_api.this[0].protocol_type == "HTTP"
    error_message = "The first Terrable API must use API Gateway HTTP APIs."
  }
}

run "exposes_the_api_identity" {
  command = apply

  variables {
    api_name = "terrable-methodology-test"
  }

  assert {
    condition     = output.api_id == "api-123"
    error_message = "The module must expose the API Gateway ID."
  }

  assert {
    condition     = output.api_endpoint == "https://api-123.execute-api.us-east-1.amazonaws.com"
    error_message = "The module must expose the API Gateway endpoint."
  }

  assert {
    condition     = output.execution_arn == "arn:aws:execute-api:us-east-1:123456789012:api-123"
    error_message = "The module must expose the API Gateway execution ARN."
  }
}
