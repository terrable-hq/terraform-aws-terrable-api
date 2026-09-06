mock_provider "aws" {
  mock_resource "aws_apigatewayv2_api" { defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:api" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/worker" } }
  mock_resource "aws_sqs_queue" { defaults = { arn = "arn:aws:sqs:us-east-1:123456789012:jobs" } }
  mock_resource "aws_lambda_function" { defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:worker", invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:worker/invocations" } }
}
mock_provider "packager" {}
variables {
  api_name = "sqs-test"
  handlers = {
    Worker = { source = "./worker.ts" }
  }
}
run "handler_without_http" {
  command = plan
  assert {
    condition     = length(aws_lambda_function.handlers) == 1 && length(aws_apigatewayv2_route.routes) == 0
    error_message = "Queue workers must not require HTTP routes."
  }
}
run "managed_and_existing_queues" {
  command = apply
  variables {
    handlers = {
      Worker = { source = "./worker.ts", timeout = 20 }
      Web    = { source = "./web.ts", http = { GET = "/" } }
    }
    sqs_triggers = {
      Jobs = { handler = "Worker", queue = {} }
      External = {
        handler                            = "Worker"
        queue_arn                          = "arn:aws:sqs:us-east-1:123456789012:external"
        batch_size                         = 25
        maximum_batching_window_in_seconds = 2
        report_batch_item_failures         = true
        maximum_concurrency                = 5
        enabled                            = false
      }
    }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers) == 1 && aws_sqs_queue.triggers["Jobs"].visibility_timeout_seconds == 120 && aws_sqs_queue.triggers["Jobs"].name == "sqs-test-Jobs"
    error_message = "Only managed queues should be created, with timeout-aware visibility."
  }
  assert {
    condition = (
      aws_lambda_event_source_mapping.sqs["Jobs"].event_source_arn == aws_sqs_queue.triggers["Jobs"].arn &&
      aws_lambda_event_source_mapping.sqs["Jobs"].batch_size == 10 &&
      aws_lambda_event_source_mapping.sqs["Jobs"].enabled &&
      aws_lambda_event_source_mapping.sqs["External"].batch_size == 25 &&
      aws_lambda_event_source_mapping.sqs["External"].maximum_batching_window_in_seconds == 2 &&
      !aws_lambda_event_source_mapping.sqs["External"].enabled &&
      aws_lambda_event_source_mapping.sqs["External"].scaling_config[0].maximum_concurrency == 5 &&
      toset(aws_lambda_event_source_mapping.sqs["External"].function_response_types) == toset(["ReportBatchItemFailures"])
    )
    error_message = "Both queues must map to the worker with configured batching and failure handling."
  }
  assert {
    condition = (
      length(aws_iam_role_policy.sqs) == 1 &&
      toset(jsondecode(aws_iam_role_policy.sqs["Worker"].policy).Statement[0].Resource) == toset([aws_sqs_queue.triggers["Jobs"].arn, "arn:aws:sqs:us-east-1:123456789012:external"]) &&
      toset(jsondecode(aws_iam_role_policy.sqs["Worker"].policy).Statement[0].Action) == toset(["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"])
    )
    error_message = "Only the worker may consume its exact queues."
  }
}

run "rejects_missing_queue" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker" } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_both_queue_modes" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = {}, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs" } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_large_batch_without_window" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = {}, batch_size = 11 } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_invalid_batch" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = {}, batch_size = 0 } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_fractional_window" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = {}, maximum_batching_window_in_seconds = 0.5 } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_invalid_concurrency" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = {}, maximum_concurrency = 1 } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_invalid_arn" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue_arn = "*" } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_fifo_batch" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", batch_size = 11, maximum_batching_window_in_seconds = 1 } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_short_visibility" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = { visibility_timeout_seconds = 1 } } }
  }
  expect_failures = [var.sqs_triggers]
}

run "rejects_invalid_redrive" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue = { dead_letter_queue_arn = "*", max_receive_count = 0 } } }
  }
  expect_failures = [var.sqs_triggers]
}

run "reserves_sqs_policy_name" {
  command = plan
  variables {
    global_inline_policies = { SQS = "{}" }
  }
  expect_failures = [var.global_inline_policies]
}
run "managed_queue_tuning_and_outputs" {
  command = apply
  variables {
    tags = { Team = "workers" }
    sqs_triggers = {
      Jobs = {
        handler = "Worker"
        queue = {
          name                       = "custom-jobs"
          visibility_timeout_seconds = 60
          dead_letter_queue_arn      = "arn:aws:sqs:us-east-1:123456789012:failed"
          max_receive_count          = 3
        }
      }
    }
  }
  assert {
    condition = (
      aws_lambda_event_source_mapping.sqs["Jobs"].tags["Team"] == "workers" &&
      aws_lambda_event_source_mapping.sqs["Jobs"].tags["terrable:deployment"] == var.api_name &&
      aws_sqs_queue.triggers["Jobs"].name == "custom-jobs" &&
      aws_sqs_queue.triggers["Jobs"].visibility_timeout_seconds == 60 &&
      aws_sqs_queue.triggers["Jobs"].sqs_managed_sse_enabled &&
      aws_sqs_queue.triggers["Jobs"].tags["Team"] == "workers" &&
      aws_sqs_queue.triggers["Jobs"].tags["terrable:deployment"] == var.api_name &&
      jsondecode(aws_sqs_queue.triggers["Jobs"].redrive_policy).maxReceiveCount == 3 &&
      jsondecode(aws_sqs_queue.triggers["Jobs"].redrive_policy).deadLetterTargetArn == "arn:aws:sqs:us-east-1:123456789012:failed"
    )
    error_message = "Managed queues must preserve names, visibility, encryption, tags and redrive configuration."
  }
  assert {
    condition = (
      output.sqs_queue_arns["Jobs"] == aws_sqs_queue.triggers["Jobs"].arn &&
      output.sqs_queue_urls["Jobs"] == aws_sqs_queue.triggers["Jobs"].url &&
      output.sqs_event_source_mapping_ids["Jobs"] == aws_lambda_event_source_mapping.sqs["Jobs"].uuid &&
      aws_lambda_event_source_mapping.sqs["Jobs"].function_name == aws_lambda_function.handlers["Worker"].arn
    )
    error_message = "Expose usable queue and mapping identifiers bound to the selected worker."
  }
}
run "no_triggers_create_no_sqs_resources" {
  command = plan
  assert {
    condition     = length(aws_sqs_queue.triggers) == 0 && length(aws_lambda_event_source_mapping.sqs) == 0 && length(aws_iam_role_policy.sqs) == 0
    error_message = "Existing consumers must gain no SQS resources."
  }
}
run "accepts_existing_fifo_defaults" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Worker", queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo" } }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers) == 0 && aws_lambda_event_source_mapping.sqs["Jobs"].batch_size == 10
    error_message = "Existing FIFO queues must use valid defaults without being managed."
  }
}
run "rejects_unknown_handler" {
  command = plan
  variables {
    sqs_triggers = { Jobs = { handler = "Missing", queue = {} } }
  }
  expect_failures = [var.sqs_triggers]
}
run "reserves_handler_sqs_policy_name" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", inline_policies = { SqS = "{}" } } }
  }
  expect_failures = [var.handlers]
}
