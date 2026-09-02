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

variables {
  api_name       = "terrable-timeout-test"
  api_gateway_v1 = {}
  handlers = {
    Echo = {
      source = "./src/Echo.ts"
      http   = { GET = "/" }
    }
    Other = {
      source = "./src/Other.ts"
      http   = { PUT = "/" }
    }
  }
}

run "uses_three_seconds_by_default" {
  command = apply

  assert {
    condition = alltrue([
      for function in values(aws_lambda_function.handlers) : function.timeout == 3
    ])
    error_message = "Handlers must retain the existing 3-second timeout by default."
  }
}

run "applies_global_timeout_with_per_handler_override" {
  command = apply

  variables {
    timeout = 30
    handlers = {
      Echo = {
        source  = "./src/Echo.ts"
        http    = { GET = "/" }
        timeout = 45
      }
      Other = {
        source = "./src/Other.ts"
        http   = { PUT = "/" }
      }
    }
  }

  assert {
    condition = (
      aws_lambda_function.handlers["Echo"].timeout == 45 &&
      aws_lambda_function.handlers["Other"].timeout == 30
    )
    error_message = "A handler timeout must override the module-wide timeout without affecting other handlers."
  }
}

run "keeps_mixed_timeouts_stable" {
  command = plan

  variables {
    timeout = 30
    handlers = {
      Echo = {
        source  = "./src/Echo.ts"
        http    = { GET = "/" }
        timeout = 45
      }
      Other = {
        source = "./src/Other.ts"
        http   = { PUT = "/" }
      }
    }
  }

  assert {
    condition = (
      aws_lambda_function.handlers["Echo"].timeout == 45 &&
      aws_lambda_function.handlers["Other"].timeout == 30
    )
    error_message = "Replanning the applied mixed timeout configuration must preserve both timeout values."
  }
}

run "accepts_lambda_timeout_boundaries" {
  command = plan

  variables {
    timeout = 1
    handlers = {
      Echo = {
        source  = "./src/Echo.ts"
        http    = { GET = "/" }
        timeout = 900
      }
    }
  }

  assert {
    condition = (
      aws_lambda_function.handlers["Echo"].timeout == 900
    )
    error_message = "Lambda timeout validation must accept the inclusive 1-900 second range."
  }
}

run "rejects_global_timeout_outside_lambda_range" {
  command = plan

  variables {
    timeout = 0
  }

  expect_failures = [var.timeout]
}

run "rejects_handler_timeout_outside_lambda_range" {
  command = plan

  variables {
    handlers = {
      Echo = {
        source  = "./src/Echo.ts"
        http    = { GET = "/" }
        timeout = 901
      }
    }
  }

  expect_failures = [var.handlers]
}

run "rejects_fractional_timeout_seconds" {
  command = plan

  variables {
    timeout = 1.5
  }

  expect_failures = [var.timeout]
}
