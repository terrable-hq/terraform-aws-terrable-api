mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" { defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest" } }
  mock_resource "aws_apigatewayv2_api" { defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:api" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/worker" } }
  mock_resource "aws_sqs_queue" { defaults = { arn = "arn:aws:sqs:us-east-1:123456789012:jobs" } }
  mock_resource "aws_lambda_function" { defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:worker", invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:worker/invocations" } }
}
mock_provider "packager" {}
variables {
  api_name = "resource-outputs"
  handlers = { Worker = { source = "./worker.ts" } }
  authorizers = {
    Gate  = { lambda = { source = "./gate.ts" } }
    Users = { cognito = { user_pool_arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_Example", client_ids = ["client"] } }
  }
}
run "exposes_handler_resource_identifiers" {
  command = apply
  assert {
    condition = (
      keys(output.handlers) == ["Worker"] &&
      output.handlers.Worker.function_name == aws_lambda_function.handlers["Worker"].function_name &&
      output.handlers.Worker.function_arn == aws_lambda_function.handlers["Worker"].arn &&
      output.handlers.Worker.invoke_arn == aws_lambda_function.handlers["Worker"].invoke_arn &&
      output.handlers.Worker.role_name == aws_iam_role.handlers["Worker"].name &&
      output.handlers.Worker.role_arn == aws_iam_role.handlers["Worker"].arn &&
      output.handlers.Worker.log_group_name == aws_cloudwatch_log_group.handlers["Worker"].name &&
      output.handlers.Worker.log_group_arn == aws_cloudwatch_log_group.handlers["Worker"].arn &&
      length(keys(output.handlers.Worker)) == 7
    )
    error_message = "Callers need function, role and log identifiers without exposing deployment internals or environment secrets."
  }
  assert {
    condition = (
      output.authorizers.Gate.id == aws_apigatewayv2_authorizer.lambda["Gate"].id &&
      output.authorizers.Gate.function.function_arn == aws_lambda_function.handlers[jsonencode(["authorizer", "Gate"])].arn &&
      output.authorizers.Gate.function.role_arn == aws_iam_role.handlers[jsonencode(["authorizer", "Gate"])].arn &&
      output.authorizers.Gate.function.log_group_name == aws_cloudwatch_log_group.handlers[jsonencode(["authorizer", "Gate"])].name &&
      output.authorizers.Users.id == aws_apigatewayv2_authorizer.cognito["Users"].id &&
      output.authorizers.Users.function == null
    )
    error_message = "Authorizers must expose their API identifiers and Lambda resources by public input name."
  }
}
run "empty_resource_outputs" {
  command = plan
  variables {
    handlers    = {}
    authorizers = {}
  }
  assert {
    condition     = length(output.handlers) == 0 && length(output.authorizers) == 0 && length(output.sqs) == 0
    error_message = "Omitted features must expose empty maps."
  }
}

run "rest_authorizer_outputs_use_the_same_public_shape" {
  command = apply
  variables {
    api_gateway_v1 = {}
    authorizers = {
      Gate  = { lambda = { source = "./gate.ts" } }
      Users = { cognito = { user_pool_arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_Example" } }
    }
  }
  assert {
    condition = (
      output.authorizers.Gate.id == aws_api_gateway_authorizer.lambda["Gate"].id &&
      output.authorizers.Users.id == aws_api_gateway_authorizer.cognito["Users"].id &&
      output.authorizers.Gate.function.function_name == "resource-outputs-authorizer-Gate" &&
      output.authorizers.Users.function == null &&
      output.handlers.Worker.function_name == "resource-outputs-Worker"
    )
    error_message = "REST and HTTP callers must receive the same resource output shape."
  }
}
