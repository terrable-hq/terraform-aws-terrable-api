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
    artifact_path = "/build/echo.zip"
    base64sha256  = "echo-artifact-hash"
  }
}

override_data {
  target = data.packager_bundle.handlers["Other"]
  values = {
    artifact_path = "/build/other.zip"
    base64sha256  = "other-artifact-hash"
  }
}

override_resource {
  target = aws_lambda_function.handlers["Echo"]
  values = {
    arn        = "arn:aws:lambda:us-east-1:123456789012:function:echo"
    version    = "7"
    invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:echo/invocations"
  }
}

override_resource {
  target = aws_lambda_function.handlers["Other"]
  values = {
    arn        = "arn:aws:lambda:us-east-1:123456789012:function:other"
    version    = "4"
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

run "versioning_is_opt_in" {
  command = plan
  assert {
    condition     = alltrue([for f in aws_lambda_function.handlers : f.publish == false]) && length(output.lambda_version_retention) == 0
    error_message = "Default deployments must remain unversioned without cleanup targets."
  }
}
run "published_versions_have_scoped_retention" {
  command = apply
  variables {
    publish_function_versions = true
    retain_function_versions  = 5
  }
  assert {
    condition     = alltrue([for f in aws_lambda_function.handlers : f.publish]) && length(output.lambda_version_retention) == 2 && alltrue([for f in output.lambda_version_retention : f.retain == 5])
    error_message = "Published functions must expose their configured cleanup policy."
  }
  assert {
    condition     = output.lambda_version_retention[0].function_arn == "arn:aws:lambda:us-east-1:123456789012:function:echo" && output.lambda_version_retention[0].deployed_version == "7" && output.lambda_version_retention[1].function_arn == "arn:aws:lambda:us-east-1:123456789012:function:other" && output.lambda_version_retention[1].deployed_version == "4"
    error_message = "Cleanup must target exact provider-returned function ARNs and preserve the deployed versions."
  }
}
run "publishing_without_pruning" {
  command = plan
  variables { publish_function_versions = true }
  assert {
    condition     = alltrue([for f in aws_lambda_function.handlers : f.publish]) && length(output.lambda_version_retention) == 0
    error_message = "Publishing alone must not enable deletion."
  }
}
run "retention_requires_publishing" {
  command = plan
  variables { retain_function_versions = 5 }
  expect_failures = [var.retain_function_versions]
}
run "retention_rejects_zero" {
  command = plan
  variables {
    publish_function_versions = true
    retain_function_versions  = 0
  }
  expect_failures = [var.retain_function_versions]
}
run "retention_rejects_fraction" {
  command = plan
  variables {
    publish_function_versions = true
    retain_function_versions  = 1.5
  }
  expect_failures = [var.retain_function_versions]
}
