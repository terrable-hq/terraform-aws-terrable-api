mock_provider "aws" {
  mock_resource "aws_apigatewayv2_api" {
    defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:api" }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:worker" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:rule/test" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/handler" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/handler" }
  }
}
mock_provider "packager" {}
override_resource {
  target = aws_lambda_function.handlers["Shared"]
  values = { arn = "arn:aws:lambda:us-east-1:123456789012:function:shared" }
}
variables {
  api_name = "scheduled-test"
  handlers = {
    Worker = { source = "./src/Worker.ts" }
  }
}
run "function_without_http" {
  command = plan
  assert {
    condition     = length(aws_lambda_function.handlers) == 1 && length(local.http_routes) == 0
    error_message = "Functions must exist independently of HTTP routes."
  }
}
run "multiple_independent_schedules" {
  command = apply
  variables {
    handlers = {
      Worker = { source = "./src/Worker.ts" }
      Shared = { source = "./src/Shared.ts", http = { GET = "/" } }
    }
    schedules = {
      frequent = { handler = "Worker", expression = "rate(5 minutes)", input = "{\"job\":\"refresh\"}" }
      daily    = { handler = "Worker", expression = "cron(0 12 * * ? *)", enabled = false }
      shared   = { handler = "Shared", expression = "rate(1 hour)" }
    }
  }
  assert {
    condition     = length(aws_lambda_function.handlers) == 2 && length(local.http_routes) == 1 && length(aws_cloudwatch_event_rule.schedules) == 3
    error_message = "Schedules must share functions independently of HTTP routes."
  }
  assert {
    condition     = aws_cloudwatch_event_rule.schedules["frequent"].schedule_expression == "rate(5 minutes)" && aws_cloudwatch_event_rule.schedules["frequent"].state == "ENABLED" && aws_cloudwatch_event_rule.schedules["daily"].schedule_expression == "cron(0 12 * * ? *)" && aws_cloudwatch_event_rule.schedules["daily"].state == "DISABLED"
    error_message = "Rate, cron and enablement must reach EventBridge."
  }
  assert {
    condition     = aws_cloudwatch_event_target.schedules["frequent"].input == "{\"job\":\"refresh\"}" && aws_cloudwatch_event_target.schedules["daily"].input == null
    error_message = "Optional JSON input must be preserved, with the default event used when absent."
  }
  assert {
    condition = alltrue([for key, schedule in var.schedules :
      aws_cloudwatch_event_target.schedules[key].arn == aws_lambda_function.handlers[schedule.handler].arn &&
      aws_cloudwatch_event_target.schedules[key].rule == aws_cloudwatch_event_rule.schedules[key].name &&
      aws_lambda_permission.schedules[key].function_name == aws_lambda_function.handlers[schedule.handler].function_name &&
      aws_lambda_permission.schedules[key].source_arn == aws_cloudwatch_event_rule.schedules[key].arn &&
      aws_lambda_permission.schedules[key].principal == "events.amazonaws.com" &&
      aws_lambda_permission.schedules[key].action == "lambda:InvokeFunction"
    ]) && length(distinct([for permission in values(aws_lambda_permission.schedules) : permission.statement_id])) == 3
    error_message = "Every schedule needs its own target and unique, rule-scoped invoke permission."
  }
  assert {
    condition     = aws_cloudwatch_event_rule.schedules["daily"].tags["terrable:deployment"] == var.api_name
    error_message = "Scheduled rules must receive deployment tags."
  }
}
run "removing_schedules_keeps_function" {
  command = apply
  assert {
    condition     = length(aws_cloudwatch_event_rule.schedules) == 0 && length(aws_cloudwatch_event_target.schedules) == 0 && length(aws_lambda_permission.schedules) == 0 && length(aws_lambda_function.handlers) == 1
    error_message = "Removing all schedules must preserve the declared function."
  }
}
run "rejects_unknown_handler" {
  command = plan
  variables { schedules = { bad = { handler = "Missing", expression = "rate(1 hour)" } } }
  expect_failures = [var.schedules]
}
run "rejects_invalid_expression" {
  command = plan
  variables { schedules = { bad = { handler = "Worker", expression = "every day" } } }
  expect_failures = [var.schedules]
}
run "rejects_invalid_json" {
  command = plan
  variables { schedules = { bad = { handler = "Worker", expression = "rate(1 hour)", input = "invalid" } } }
  expect_failures = [var.schedules]
}
run "rejects_explicit_null_http" {
  command = plan
  variables { handlers = { Worker = { source = "./Worker.ts", http = null } } }
  expect_failures = [var.handlers]
}
run "accepts_dotted_schedule_keys_with_valid_permission_ids" {
  command = apply
  variables { schedules = { "worker.daily" = { handler = "Worker", expression = "rate(1 day)" } } }
  assert {
    condition     = can(regex("^[A-Za-z0-9_-]+$", aws_lambda_permission.schedules["worker.daily"].statement_id)) && length(aws_cloudwatch_event_rule.schedules["worker.daily"].name) <= 64
    error_message = "Schedule keys must produce valid bounded AWS identifiers."
  }
}
run "schedule_only_rest_api" {
  command = plan
  variables {
    api_gateway_v1 = {}
    schedules      = { daily = { handler = "Worker", expression = "rate(1 day)" } }
  }
  assert {
    condition     = length(aws_cloudwatch_event_rule.schedules) == 1 && length(aws_api_gateway_method.routes) == 0 && length(aws_api_gateway_stage.this) == 0
    error_message = "Scheduled functions must also work with an empty REST API."
  }
}
run "rejects_zero_rate" {
  command = plan
  variables { schedules = { bad = { handler = "Worker", expression = "rate(0 minutes)" } } }
  expect_failures = [var.schedules]
}
run "rejects_wrong_rate_units" {
  command = plan
  variables { schedules = { bad = { handler = "Worker", expression = "rate(1 hours)" } } }
  expect_failures = [var.schedules]
}
run "rejects_five_field_cron" {
  command = plan
  variables { schedules = { bad = { handler = "Worker", expression = "cron(0 12 * * *)" } } }
  expect_failures = [var.schedules]
}
run "rejects_invalid_key" {
  command = plan
  variables { schedules = { "bad key" = { handler = "Worker", expression = "rate(1 day)" } } }
  expect_failures = [var.schedules]
}
