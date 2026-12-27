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
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
    }
  }
  mock_resource "aws_api_gateway_stage" {
    defaults = {
      invoke_url = "https://rest-api.execute-api.us-east-1.amazonaws.com/default"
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

override_resource {
  target = aws_lambda_function.handlers["Echo"]
  values = {
    invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:echo/invocations"
  }
}

override_resource {
  target = aws_lambda_function.handlers["Other"]
  values = {
    invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:other/invocations"
  }
}

variables {
  api_name       = "terrable-lambda-test"
  api_gateway_v1 = {}
  handlers = {
    Echo = {
      source = "./src/Echo.ts"
      http   = { GET = "/", POST = "/" }
    }
    Other = {
      source = "./src/Other.ts"
      http   = { PUT = "/" }
    }
  }
}

run "bundles_each_handler_once_and_deploys_its_artifact" {
  command = apply

  assert {
    condition     = length(data.packager_bundle.handlers) == 2 && length(aws_lambda_function.handlers) == 2
    error_message = "Handlers must be bundled and deployed once each, not once per HTTP method."
  }

  assert {
    condition = alltrue([
      for name, handler in var.handlers :
      data.packager_bundle.handlers[name].name == "${var.api_name}-${name}" &&
      data.packager_bundle.handlers[name].handler == handler.source &&
      data.packager_bundle.handlers[name].target_runtime == "nodejs24.x" &&
      data.packager_bundle.handlers[name].working_directory == path.root &&
      data.packager_bundle.handlers[name].output_directory == ".terrable/build" &&
      aws_lambda_function.handlers[name].filename == data.packager_bundle.handlers[name].artifact_path &&
      aws_lambda_function.handlers[name].source_code_hash == data.packager_bundle.handlers[name].base64sha256 &&
      aws_lambda_function.handlers[name].handler == "index.handler" &&
      aws_lambda_function.handlers[name].runtime == "nodejs24.x" &&
      aws_lambda_function.handlers[name].role == aws_iam_role.handlers[name].arn
    ])
    error_message = "Each Lambda must use its own Packager artifact/hash, caller-relative source, and Node.js handler contract."
  }

  assert {
    condition = alltrue([
      for name, handler in var.handlers :
      jsondecode(aws_iam_role.handlers[name].assume_role_policy).Statement[0].Principal.Service == "lambda.amazonaws.com" &&
      toset(jsondecode(aws_iam_role_policy.logs[name].policy).Statement[0].Action) == toset(["logs:CreateLogStream", "logs:PutLogEvents"]) &&
      jsondecode(aws_iam_role_policy.logs[name].policy).Statement[0].Resource == "${aws_cloudwatch_log_group.handlers[name].arn}:*"
    ])
    error_message = "Each Lambda must have its own execution role, allowed to write only its own log group."
  }
}

run "connects_root_methods_to_their_handlers_and_deploys_a_stage" {
  command = apply

  assert {
    condition = alltrue([
      for route, handler_name in { "GET /" = "Echo", "POST /" = "Echo", "PUT /" = "Other" } :
      aws_api_gateway_integration.routes[route].uri == aws_lambda_function.handlers[handler_name].invoke_arn &&
      aws_api_gateway_integration.routes[route].type == "AWS_PROXY" &&
      aws_api_gateway_integration.routes[route].integration_http_method == "POST" &&
      aws_api_gateway_integration.routes[route].http_method == aws_api_gateway_method.routes[route].http_method &&
      aws_lambda_permission.routes[route].function_name == aws_lambda_function.handlers[handler_name].function_name &&
      aws_lambda_permission.routes[route].principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.routes[route].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.routes[route].source_arn == "${aws_api_gateway_rest_api.this[0].execution_arn}/default/${split(" ", route)[0]}/"
    ])
    error_message = "Each method must invoke the correct Lambda through a proxy integration and a stage/method/root-scoped permission."
  }

  assert {
    condition = (
      aws_api_gateway_stage.this[0].stage_name == "default" &&
      aws_api_gateway_stage.this[0].deployment_id == aws_api_gateway_deployment.this[0].id &&
      output.api_endpoint == "https://rest-api.execute-api.us-east-1.amazonaws.com/default"
    )
    error_message = "The REST API must expose its deployed default stage URL."
  }
}

run "fingerprints_route_configuration_not_provider_metadata" {
  command = apply

  override_resource {
    target = aws_api_gateway_integration.routes["GET /"]
    values = {
      cache_namespace        = "provider-generated-cache-key"
      response_transfer_mode = "BUFFERED"
    }
  }

  assert {
    condition = aws_api_gateway_deployment.this[0].triggers.redeployment == sha1(jsonencode({
      for route, handler_name in { "GET /" = "Echo", "POST /" = "Echo", "PUT /" = "Other" } : route => {
        rest_api_id                        = aws_api_gateway_rest_api.this[0].id
        resource_id                        = aws_api_gateway_rest_api.this[0].root_resource_id
        http_method                        = split(" ", route)[0]
        authorization                      = "NONE"
        integration_http_method            = "POST"
        type                               = "AWS_PROXY"
        uri                                = aws_lambda_function.handlers[handler_name].invoke_arn
      }
    }))
    error_message = "Deployment fingerprints must cover configured routes and handler bindings, excluding provider-generated integration metadata."
  }
}

run "supports_a_writable_custom_build_directory" {
  command = plan
  variables {
    build_directory = "/state/build"
  }
  assert {
    condition     = data.packager_bundle.handlers["Echo"].output_directory == "/state/build"
    error_message = "Consumers must be able to keep artifacts on a writable volume separate from source."
  }
}

run "uses_the_caller_selected_lambda_runtime" {
  command = plan
  variables {
    runtime = "nodejs22.x"
  }
  assert {
    condition = alltrue([
      for function in values(aws_lambda_function.handlers) : function.runtime == "nodejs22.x"
    ])
    error_message = "Every Lambda must use the caller-selected runtime."
  }
}

run "creates_handler_log_groups_with_global_retention" {
  command = plan
  variables {
    log_retention_days = 3
  }

  assert {
    condition = (
      length(aws_cloudwatch_log_group.handlers) == length(var.handlers) &&
      alltrue([
        for name in keys(var.handlers) :
        aws_cloudwatch_log_group.handlers[name].name == "/aws/lambda/${var.api_name}-${name}" &&
        aws_cloudwatch_log_group.handlers[name].retention_in_days == 3
      ])
    )
    error_message = "Every handler must have a conventionally named log group using the module-wide retention period."
  }
}

run "merges_global_and_handler_environment_variables_per_handler" {
  command = plan
  variables {
    global_environment_variables = {
      GLOBAL_ONLY = "shared"
      OVERRIDDEN  = "global"
    }
    handlers = {
      Echo = {
        source = "./src/Echo.ts"
        http   = { GET = "/", POST = "/" }
        environment_variables = {
          ECHO_ONLY  = "echo"
          OVERRIDDEN = "echo"
        }
      }
      Other = {
        source = "./src/Other.ts"
        http   = { PUT = "/" }
        environment_variables = {
          OTHER_ONLY = "other"
        }
      }
    }
  }

  assert {
    condition = nonsensitive(aws_lambda_function.handlers["Echo"].environment[0].variables) == tomap({
      GLOBAL_ONLY = "shared"
      ECHO_ONLY   = "echo"
      OVERRIDDEN  = "echo"
    })
    error_message = "Handler environment variables must merge with global values and override duplicate keys."
  }

  assert {
    condition = nonsensitive(aws_lambda_function.handlers["Other"].environment[0].variables) == tomap({
      GLOBAL_ONLY = "shared"
      OTHER_ONLY  = "other"
      OVERRIDDEN  = "global"
    })
    error_message = "Environment variables must remain isolated between handlers."
  }

  assert {
    condition = (
      issensitive(var.global_environment_variables) &&
      issensitive(aws_lambda_function.handlers["Echo"].environment[0].variables) &&
      issensitive(aws_lambda_function.handlers["Other"].environment[0].variables)
    )
    error_message = "Global inputs and merged Lambda environment values must remain sensitive."
  }
}

run "omits_environment_configuration_when_no_values_are_set" {
  command = plan

  assert {
    condition = alltrue([
      for function in values(aws_lambda_function.handlers) : length(function.environment) == 0
    ])
    error_message = "Handlers without global or local environment variables must not gain an environment block."
  }
}

run "normalizes_any_and_scopes_its_permission_to_the_root" {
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
      aws_api_gateway_method.routes["ANY /"].http_method == "ANY" &&
      aws_lambda_permission.routes["ANY /"].source_arn == "arn:aws:execute-api:us-east-1:123456789012:rest-api/default/*/"
    )
    error_message = "ANY must normalize to uppercase and wildcard only the invocation method, not the stage or path."
  }
}

run "keeps_empty_v2_creation_free_of_lambda_resources" {
  command = apply
  variables {
    api_gateway_v1 = null
    handlers       = {}
  }
  assert {
    condition = (
      length(aws_apigatewayv2_api.this) == 1 &&
      length(data.packager_bundle.handlers) == 0 && length(aws_lambda_function.handlers) == 0 &&
      length(aws_iam_role.handlers) == 0 && length(aws_cloudwatch_log_group.handlers) == 0
    )
    error_message = "An empty V2 API must not package or create Lambda infrastructure."
  }
}

run "does_not_deploy_an_empty_rest_api" {
  command = apply
  variables {
    handlers = {}
  }
  assert {
    condition = (
      length(data.packager_bundle.handlers) == 0 && length(aws_lambda_function.handlers) == 0 &&
      length(aws_api_gateway_deployment.this) == 0 && length(aws_api_gateway_stage.this) == 0 && output.api_endpoint == null
    )
    error_message = "An empty REST API must not try to deploy without methods or produce an endpoint."
  }
}

run "uses_the_resolved_export_from_the_bundle" {
  command = apply
  variables {
    handlers = { Orders = { source = "./orders.ts >> index.create" } }
  }
  override_data {
    target = data.packager_bundle.handlers["Orders"]
    values = { resolved_handler = "index.create" }
  }
  assert {
    condition = (
      data.packager_bundle.handlers["Orders"].handler == "./orders.ts >> index.create" &&
      aws_lambda_function.handlers["Orders"].handler == "index.create"
    )
    error_message = "Forward the full source selector and deploy the Lambda handler returned by Packager."
  }
}

run "selects_runtimes_per_source_and_forwards_includes" {
  command = apply
  variables {
    runtime = "nodejs22.x"
    handlers = {
      Health  = { source = "health.ts" }
      Legacy  = { source = "legacy.js", runtime = "nodejs24.x" }
      Worker  = { source = "worker.go" }
      Report  = { source = "report.py >> report.run", runtime = "python3.14", include = ["lib/helper.py", "data.txt"] }
      Billing = { source = "billing.rb" }
      Orders  = { source = "Orders.java>>shop.Orders::create" }
      Api     = { source = "Api.csproj" }
      Script  = { source = "Script.cs" }
    }
  }
  assert {
    condition = alltrue([for name, runtime in {
      Health  = "nodejs22.x", Legacy = "nodejs24.x", Worker = "provided.al2023", Report = "python3.14",
      Billing = "ruby3.4", Orders = "java21", Api = "dotnet10", Script = "dotnet10"
      } : data.packager_bundle.handlers[name].target_runtime == runtime &&
      aws_lambda_function.handlers[name].runtime == runtime
    ])
    error_message = "Each build and Lambda must agree on its runtime, including explicit overrides."
  }
  assert {
    condition = (
      data.packager_bundle.handlers["Report"].include == toset(["lib/helper.py", "data.txt"]) &&
      data.packager_bundle.handlers["Report"].handler == "report.py >> report.run" &&
      data.packager_bundle.handlers["Health"].include == null
    )
    error_message = "Include files and named exports must stay local to the selected function."
  }
}

run "rejects_an_empty_handler_runtime" {
  command = plan
  variables { handlers = { Bad = { source = "f.ts", runtime = " " } } }
  expect_failures = [var.handlers]
}

run "rejects_non_string_includes" {
  command = plan
  variables { handlers = { Bad = { source = "f.py", include = ["lib.py", 7] } } }
  expect_failures = [var.handlers]
}
