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
  api_name                     = "lambda-auth-test"
  global_environment_variables = { SHARED = "global" }
  authorizers                  = { Staff = { lambda = { source = "./Staff.ts", timeout = 8, environment_variables = { SHARED = "local" } } } }
  handlers                     = { Account = { source = "./Account.ts", authorizer = "Staff", http = { GET = "/", POST = "/", HEAD = { path = "/", authorizer = null } } } }
}
run "deploys_one_reusable_authorizer_function" {
  command = apply
  assert {
    condition     = length(aws_lambda_function.handlers) == 2 && length(aws_apigatewayv2_integration.handlers) == 1 && aws_apigatewayv2_route.routes["GET /"].authorizer_id != null && aws_apigatewayv2_route.routes["HEAD /"].authorizer_id == null
    error_message = "Authorizer functions must be deployed once without HTTP integrations and attached to protected routes only."
  }
  assert {
    condition     = try(aws_lambda_function.handlers[jsonencode(["authorizer", "Staff"])].function_name == "lambda-auth-test-authorizer-Staff" && aws_lambda_function.handlers[jsonencode(["authorizer", "Staff"])].timeout == 8 && nonsensitive(aws_lambda_function.handlers[jsonencode(["authorizer", "Staff"])].environment[0].variables["SHARED"]) == "local", false)
    error_message = "Authorizer Lambdas must use distinct names and the existing function defaults/override contract."
  }
}
run "supports_rest_request_authorizers" {
  command = apply
  variables { api_gateway_v1 = {} }
  assert {
    condition     = aws_api_gateway_method.routes["GET /"].authorization == "CUSTOM" && aws_api_gateway_method.routes["GET /"].authorizer_id != null
    error_message = "REST methods must be attached to the Lambda authorizer."
  }
}
run "rejects_token_on_v2" {
  command = plan
  variables { authorizers = { Staff = { lambda = { source = "./Staff.ts", type = "TOKEN" } } } }
  expect_failures = [var.authorizers]
}
run "rejects_simple_responses_on_payload_one" {
  command = plan
  variables { authorizers = { Staff = { lambda = { source = "./Staff.ts", payload_format_version = "1.0", enable_simple_responses = true } } } }
  expect_failures = [var.authorizers]
}
run "rejects_v2_options_on_rest" {
  command = plan
  variables {
    api_gateway_v1 = {}
    authorizers    = { Staff = { lambda = { source = "./Staff.ts", payload_format_version = "2.0" } } }
  }
  expect_failures = [var.authorizers]
}
run "rejects_invalid_cache_ttl" {
  command = plan
  variables { authorizers = { Staff = { lambda = { source = "./Staff.ts", cache_ttl_seconds = 3601 } } } }
  expect_failures = [var.authorizers]
}
run "rejects_authorizer_name_collision" {
  command = plan
  variables { handlers = { authorizer-Staff = { source = "./Account.ts", http = { GET = "/" } } } }
  expect_failures = [var.handlers]
}
run "configures_v2_policy_payload_and_ordered_cache_sources" {
  command = apply
  variables {
    authorizers = { Staff = { lambda = { source = "./Staff.ts", payload_format_version = "1.0", cache_ttl_seconds = 60, identity_sources = ["$request.header.Authorization", "$context.routeKey"] } } }
  }
  assert {
    condition     = aws_apigatewayv2_authorizer.lambda["Staff"].authorizer_payload_format_version == "1.0" && !aws_apigatewayv2_authorizer.lambda["Staff"].enable_simple_responses && aws_apigatewayv2_authorizer.lambda["Staff"].authorizer_result_ttl_in_seconds == 60 && aws_apigatewayv2_authorizer.lambda["Staff"].identity_sources == toset(["$request.header.Authorization", "$context.routeKey"])
    error_message = "V2 payload 1.0 must default to policy responses and preserve explicit cache identity sources."
  }
  assert {
    condition     = aws_lambda_permission.authorizers["Staff"].source_arn == "arn:aws:execute-api:us-east-1:123456789012:http-api/authorizers/${aws_apigatewayv2_authorizer.lambda["Staff"].id}"
    error_message = "Invoke permission must be restricted to the specific API authorizer."
  }
}
run "configures_rest_token_authorization_and_public_cors" {
  command = apply
  variables {
    api_gateway_v1 = {}
    cors           = { allow_origins = ["https://app.example"] }
    authorizers    = { Staff = { lambda = { source = "./Staff.ts", type = "TOKEN", identity_validation_expression = "^allow$", identity_sources = ["method.request.header.Authorization"], cache_ttl_seconds = 30 } } }
  }
  assert {
    condition     = aws_api_gateway_authorizer.lambda["Staff"].type == "TOKEN" && aws_api_gateway_authorizer.lambda["Staff"].identity_validation_expression == "^allow$" && aws_api_gateway_authorizer.lambda["Staff"].authorizer_result_ttl_in_seconds == 30 && aws_api_gateway_method.cors_preflight[0].authorization == "NONE"
    error_message = "REST TOKEN settings must be applied while managed CORS stays public."
  }
}

run "packages_a_named_authorizer_independently_of_its_route" {
  command = apply
  variables {
    authorizers = {
      Staff = { lambda = { source = "staff.py >> staff.check", runtime = "python3.12", include = ["auth.py"] } }
    }
  }
  override_data {
    target = data.packager_bundle.handlers["[\"authorizer\",\"Staff\"]"]
    values = { resolved_handler = "staff.check" }
  }
  assert {
    condition = (
      data.packager_bundle.handlers[jsonencode(["authorizer", "Staff"])].include == toset(["auth.py"]) &&
      data.packager_bundle.handlers[jsonencode(["authorizer", "Staff"])].handler == "staff.py >> staff.check" &&
      data.packager_bundle.handlers[jsonencode(["authorizer", "Staff"])].target_runtime == "python3.12" &&
      aws_lambda_function.handlers[jsonencode(["authorizer", "Staff"])].runtime == "python3.12" &&
      aws_lambda_function.handlers[jsonencode(["authorizer", "Staff"])].handler == "staff.check" &&
      aws_lambda_function.handlers["Account"].runtime == "nodejs24.x"
    )
    error_message = "Lambda authorizers must use their own runtime, includes and resolved handler."
  }
}

run "rejects_a_non_string_authorizer_runtime" {
  command = plan
  variables { authorizers = { Staff = { lambda = { source = "f.py", runtime = 123 } } } }
  expect_failures = [var.authorizers]
}

run "rejects_a_scalar_authorizer_include" {
  command = plan
  variables { authorizers = { Staff = { lambda = { source = "f.py", include = "lib.py" } } } }
  expect_failures = [var.authorizers]
}
