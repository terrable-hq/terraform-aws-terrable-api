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

override_data {
  target = data.packager_bundle.handlers["Echo"]
  values = {
    resolved_handler = "index.handler"
    artifact_path    = "/build/echo.zip"
    base64sha256     = "echo-artifact-hash"
  }
}

override_data {
  target = data.packager_bundle.handlers["Other"]
  values = {
    resolved_handler = "index.handler"
    artifact_path    = "/build/other.zip"
    base64sha256     = "other-artifact-hash"
  }
}

variables {
  api_name = "terrable-v2-test"
  handlers = {
    Echo = {
      source = "./src/Echo.ts"
      http   = { get = "/", POST = "/" }
    }
    Other = {
      source = "./src/Other.ts"
      http   = { PUT = "/" }
    }
  }
}

run "accepts_non_root_v2_paths" {
  command = plan
  variables {
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { GET = "/nested" }
      }
    }
  }
  assert {
    condition     = aws_apigatewayv2_route.routes["GET /nested"].route_key == "GET /nested"
    error_message = "HTTP APIs must accept ordinary non-root paths."
  }
}

run "rejects_unsupported_v2_methods" {
  command = plan
  variables {
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { TRACE = "/" }
      }
    }
  }
  expect_failures = [var.handlers]
}

run "bundles_and_deploys_v2_handlers_with_the_existing_lambda_contract" {
  command = apply

  assert {
    condition     = length(data.packager_bundle.handlers) == 2 && length(aws_lambda_function.handlers) == 2
    error_message = "V2 must bundle and deploy each handler once, regardless of method count."
  }

  assert {
    condition = alltrue([
      for name, handler in var.handlers :
      try(
        data.packager_bundle.handlers[name].handler == handler.source &&
        data.packager_bundle.handlers[name].target_runtime == "nodejs24.x" &&
        data.packager_bundle.handlers[name].working_directory == path.root &&
        data.packager_bundle.handlers[name].output_directory == ".terrable/build" &&
        aws_lambda_function.handlers[name].filename == data.packager_bundle.handlers[name].artifact_path &&
        aws_lambda_function.handlers[name].source_code_hash == data.packager_bundle.handlers[name].base64sha256 &&
        aws_lambda_function.handlers[name].runtime == "nodejs24.x" &&
        aws_lambda_function.handlers[name].handler == "index.handler" &&
        aws_lambda_function.handlers[name].memory_size == 128 &&
        aws_lambda_function.handlers[name].timeout == 3 &&
        aws_lambda_function.handlers[name].role == aws_iam_role.handlers[name].arn &&
        aws_cloudwatch_log_group.handlers[name].retention_in_days == 14 &&
        jsondecode(aws_iam_role.handlers[name].assume_role_policy).Statement[0].Principal.Service == "lambda.amazonaws.com" &&
        toset(jsondecode(aws_iam_role_policy.logs[name].policy).Statement[0].Action) == toset(["logs:CreateLogStream", "logs:PutLogEvents"]) &&
        jsondecode(aws_iam_role_policy.logs[name].policy).Statement[0].Resource == "${aws_cloudwatch_log_group.handlers[name].arn}:*",
        false
      )
    ])
    error_message = "V2 must preserve packaging, runtime, per-handler IAM and log retention settings."
  }
}

run "connects_root_routes_to_the_correct_handlers" {
  command = apply

  assert {
    condition     = length(aws_apigatewayv2_integration.handlers) == 2 && length(aws_apigatewayv2_route.routes) == 3
    error_message = "V2 must reuse one integration per handler across its root methods."
  }

  assert {
    condition = alltrue([
      for route, name in { "GET /" = "Echo", "POST /" = "Echo", "PUT /" = "Other" } :
      aws_apigatewayv2_route.routes[route].api_id == "http-api" &&
      aws_apigatewayv2_route.routes[route].route_key == route &&
      aws_apigatewayv2_route.routes[route].authorization_type == "NONE" &&
      aws_apigatewayv2_route.routes[route].target == "integrations/${aws_apigatewayv2_integration.handlers[name].id}" &&
      aws_apigatewayv2_integration.handlers[name].api_id == "http-api" &&
      aws_apigatewayv2_integration.handlers[name].integration_type == "AWS_PROXY" &&
      aws_apigatewayv2_integration.handlers[name].integration_method == "POST" &&
      aws_apigatewayv2_integration.handlers[name].integration_uri == aws_lambda_function.handlers[name].invoke_arn &&
      aws_apigatewayv2_integration.handlers[name].payload_format_version == "2.0" &&
      aws_lambda_permission.v2_routes[route].function_name == aws_lambda_function.handlers[name].function_name &&
      aws_lambda_permission.v2_routes[route].principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.v2_routes[route].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.v2_routes[route].source_arn == "arn:aws:execute-api:us-east-1:123456789012:http-api/$default/${split(" ", route)[0]}/"
    ])
    error_message = "V2 root routes must use the correct Lambda, native payload and stage/method/root-scoped permission."
  }

  assert {
    condition = (
      aws_apigatewayv2_stage.this[0].api_id == "http-api" &&
      aws_apigatewayv2_stage.this[0].name == "$default" &&
      aws_apigatewayv2_stage.this[0].auto_deploy &&
      output.api_endpoint == "https://http-api.execute-api.us-east-1.amazonaws.com" &&
      length(aws_api_gateway_rest_api.this) == 0 &&
      length(aws_api_gateway_method.routes) == 0 &&
      length(aws_api_gateway_integration.routes) == 0 &&
      length(aws_lambda_permission.routes) == 0 &&
      length(aws_api_gateway_deployment.this) == 0 &&
      length(aws_api_gateway_stage.this) == 0
    )
    error_message = "V2 must publish at the existing base URL using automatic deployments, without any V1 resources."
  }
}

run "normalizes_any_and_scopes_permission_to_the_root" {
  command = apply
  variables {
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { any = "/" }
      }
    }
  }
  assert {
    condition = (
      aws_apigatewayv2_route.routes["ANY /"].route_key == "ANY /" &&
      aws_lambda_permission.v2_routes["ANY /"].source_arn == "arn:aws:execute-api:us-east-1:123456789012:http-api/$default/*/"
    )
    error_message = "ANY must normalize and wildcard only the invocation method."
  }
}

run "does_not_deploy_an_empty_http_api" {
  command = apply
  variables {
    handlers = {}
  }
  assert {
    condition = (
      length(aws_apigatewayv2_api.this) == 1 &&
      length(aws_lambda_function.handlers) == 0 &&
      length(aws_apigatewayv2_integration.handlers) == 0 &&
      length(aws_apigatewayv2_route.routes) == 0 &&
      length(aws_lambda_permission.v2_routes) == 0 &&
      length(aws_apigatewayv2_stage.this) == 0 &&
      output.api_endpoint == "https://http-api.execute-api.us-east-1.amazonaws.com"
    )
    error_message = "Empty V2 APIs must retain their existing identity/endpoint without creating deployment infrastructure."
  }
}

run "keeps_v1_free_of_v2_route_resources" {
  command = apply
  variables {
    api_gateway_v1 = {}
  }
  assert {
    condition = (
      length(aws_apigatewayv2_api.this) == 0 &&
      length(aws_apigatewayv2_integration.handlers) == 0 &&
      length(aws_apigatewayv2_route.routes) == 0 &&
      length(aws_lambda_permission.v2_routes) == 0 &&
      length(aws_apigatewayv2_stage.this) == 0
    )
    error_message = "V1 must remain independent of V2 routes, integrations, permissions and stages."
  }
}

run "selects_rust_bootstrap_alongside_a_custom_node_runtime" {
  command = apply

  override_data {
    target = data.packager_bundle.handlers["MailboxMessages"]
    values = { resolved_handler = "bootstrap" }
  }

  variables {
    runtime = "nodejs22.x"
    handlers = {
      MailboxMessages = {
        source = "./api/src/bin/mailbox-messages.rs"
        http   = { GET = "/v1/mailbox/messages" }
      }
      Echo = {
        source = "./src/Echo.ts"
        http   = { GET = "/echo" }
      }
    }
  }

  assert {
    condition = (
      data.packager_bundle.handlers["MailboxMessages"].handler == "./api/src/bin/mailbox-messages.rs" &&
      data.packager_bundle.handlers["MailboxMessages"].target_runtime == "provided.al2023" &&
      aws_lambda_function.handlers["MailboxMessages"].filename == data.packager_bundle.handlers["MailboxMessages"].artifact_path &&
      aws_lambda_function.handlers["MailboxMessages"].source_code_hash == data.packager_bundle.handlers["MailboxMessages"].base64sha256 &&
      aws_lambda_function.handlers["MailboxMessages"].runtime == "provided.al2023" &&
      aws_lambda_function.handlers["MailboxMessages"].handler == "bootstrap" &&
      aws_apigatewayv2_route.routes["GET /v1/mailbox/messages"].target == "integrations/${aws_apigatewayv2_integration.handlers["MailboxMessages"].id}"
    )
    error_message = "A Rust source must deploy its packaged bootstrap on the OS-only runtime and serve its configured route."
  }

  assert {
    condition = (
      data.packager_bundle.handlers["Echo"].target_runtime == "nodejs22.x" &&
      aws_lambda_function.handlers["Echo"].runtime == "nodejs22.x" &&
      aws_lambda_function.handlers["Echo"].handler == "index.handler"
    )
    error_message = "TypeScript must retain the caller's selected Node.js runtime alongside Rust."
  }
}
