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
      Worker = {
        source  = "./worker.ts"
        timeout = 20
        sqs = {
          Jobs = { managed = true }
          External = {
            managed                            = false
            queue_arn                          = "arn:aws:sqs:us-east-1:123456789012:external"
            batch_size                         = 25
            maximum_batching_window_in_seconds = 2
            report_batch_item_failures         = true
            maximum_concurrency                = 5
            enabled                            = false
          }
        }
      }
      Web = { source = "./web.ts", http = { GET = "/" } }
    }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers) == 1 && aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].visibility_timeout_seconds == 120 && aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].name == "sqs-test-Worker-Jobs"
    error_message = "Only managed queues should be created, with timeout-aware visibility."
  }
  assert {
    condition = (
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].event_source_arn == aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].arn &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].batch_size == 10 &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].enabled &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "External"])].batch_size == 25 &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "External"])].maximum_batching_window_in_seconds == 2 &&
      !aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "External"])].enabled &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "External"])].scaling_config[0].maximum_concurrency == 5 &&
      toset(aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "External"])].function_response_types) == toset(["ReportBatchItemFailures"])
    )
    error_message = "Both queues must map to the worker with configured batching and failure handling."
  }
  assert {
    condition = (
      length(aws_iam_role_policy.sqs) == 1 &&
      toset(jsondecode(aws_iam_role_policy.sqs["Worker"].policy).Statement[0].Resource) == toset([aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].arn, "arn:aws:sqs:us-east-1:123456789012:external"]) &&
      toset(jsondecode(aws_iam_role_policy.sqs["Worker"].policy).Statement[0].Action) == toset(["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"])
    )
    error_message = "Only the worker may consume its exact queues."
  }
}

run "a_named_empty_input_creates_a_queue" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = {} } } }
  }
  assert {
    condition = (
      output.sqs.Worker.Jobs.managed &&
      output.sqs.Worker.Jobs.queue_name == "sqs-test-Worker-Jobs" &&
      length(aws_lambda_event_source_mapping.sqs) == 1 &&
      length(aws_sqs_queue.dead_letters) == 0
    )
    error_message = "An empty named SQS input must create a standard queue and connect it to the handler."
  }
}

run "rejects_implicit_existing_queue" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs" } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_unmanaged_without_arn" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_both_queue_modes" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs" } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_large_batch_without_window" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, batch_size = 11 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_invalid_batch" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, batch_size = 0 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_fractional_window" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, maximum_batching_window_in_seconds = 0.5 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_invalid_concurrency" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, maximum_concurrency = 1 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_invalid_arn" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "*" } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_fifo_batch" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", batch_size = 11, maximum_batching_window_in_seconds = 1 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_short_visibility" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, visibility_timeout_seconds = 1 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_invalid_redrive" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, dead_letter_queue_arn = "*", max_receive_count = 0 } } } }
  }
  expect_failures = [var.handlers]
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
    handlers = {
      Worker = {
        source = "./worker.ts"
        sqs = {
          Jobs = {
            managed                    = true
            name                       = "custom-jobs"
            visibility_timeout_seconds = 60
            dead_letter_queue_arn      = "arn:aws:sqs:us-east-1:123456789012:failed"
            max_receive_count          = 3
          }
        }
      }
    }
  }

  assert {
    condition = (
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].tags["Team"] == "workers" &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].tags["terrable:deployment"] == var.api_name &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].name == "custom-jobs" &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].visibility_timeout_seconds == 60 &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].sqs_managed_sse_enabled &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].tags["Team"] == "workers" &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].tags["terrable:deployment"] == var.api_name &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].redrive_policy).maxReceiveCount == 3 &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].redrive_policy).deadLetterTargetArn == "arn:aws:sqs:us-east-1:123456789012:failed"
    )
    error_message = "Managed queues must preserve names, visibility, encryption, tags and redrive configuration."
  }
  assert {
    condition = (
      output.sqs.Worker.Jobs.queue_arn == aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].arn &&
      output.sqs.Worker.Jobs.queue_url == aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].url &&
      output.sqs.Worker.Jobs.event_source_mapping_id == aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].uuid &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].function_name == aws_lambda_function.handlers["Worker"].arn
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
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo" } } } }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers) == 0 && aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].batch_size == 10
    error_message = "Existing FIFO queues must use valid defaults without being managed."
  }
}
run "reserves_handler_sqs_policy_name" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", inline_policies = { SqS = "{}" } } }
  }
  expect_failures = [var.handlers]
}
run "defaults_to_managed_and_exposes_both_queue_modes" {
  command = apply
  variables {
    handlers = {
      Worker = {
        source = "./worker.ts"
        sqs = {
          orders  = { max_receive_count = 5 }
          refunds = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:refunds" }
        }
      }
    }
  }
  assert {
    condition = (
      length(aws_sqs_queue.triggers) == 1 &&
      output.sqs.Worker.orders.managed && !output.sqs.Worker.refunds.managed &&
      output.sqs.Worker.refunds.queue_arn == "arn:aws:sqs:us-east-1:123456789012:refunds" &&
      output.sqs.Worker.refunds.queue_url == null &&
      output.sqs.Worker.refunds.queue_name == "refunds"
    )
    error_message = "Unmanaged inputs must expose the caller ARN without creating or looking up a queue."
  }
  assert {
    condition = (
      length(aws_sqs_queue.dead_letters) == 1 &&
      output.sqs.Worker.orders.dead_letter_queue.managed &&
      output.sqs.Worker.orders.dead_letter_queue.arn == aws_sqs_queue.dead_letters[jsonencode(["Worker", "orders"])].arn &&
      output.sqs.Worker.orders.dead_letter_queue.url == aws_sqs_queue.dead_letters[jsonencode(["Worker", "orders"])].url &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "orders"])].redrive_policy).maxReceiveCount == 5 &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "orders"])].redrive_policy).deadLetterTargetArn == output.sqs.Worker.orders.dead_letter_queue.arn &&
      output.sqs.Worker.refunds.dead_letter_queue == null
    )
    error_message = "A managed receive limit must create and expose its DLQ; existing queue redrive remains caller-owned."
  }
}
run "same_input_name_in_different_handlers_is_independent" {
  command = plan
  variables {
    handlers = {
      Worker = { source = "./worker.ts", sqs = { orders = { managed = true } } }
      Other  = { source = "./other.ts", sqs = { orders = { managed = true } } }
    }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers) == 2 && aws_sqs_queue.triggers[jsonencode(["Worker", "orders"])].name == "sqs-test-Worker-orders" && aws_sqs_queue.triggers[jsonencode(["Other", "orders"])].name == "sqs-test-Other-orders"
    error_message = "Input identities and generated queue names must include their handler."
  }
}

run "rejects_existing_retry_tuning" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs", max_receive_count = 5 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_existing_visibility_tuning" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs", visibility_timeout_seconds = 30 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_malformed_boolean" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = "true" } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_unknown_sqs_field" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = true, typo = 1 } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_null_sqs_input" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = null } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_invalid_input_name" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { "bad/name" = { managed = true } } } }
  }
  expect_failures = [var.handlers]
}
run "accepts_queue_and_dlq_arns_known_only_at_apply" {
  command = plan
  module { source = "./tests/fixtures/sqs_unknown_arns" }
}
run "rejects_null_dlq_reference" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = true, max_receive_count = 5, dead_letter_queue_arn = null } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_null_receive_limit" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { orders = { managed = true, max_receive_count = null } } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_an_input_named_like_an_automatic_dlq" {
  command = plan
  variables {
    handlers = {
      Worker = {
        source = "./worker.ts"
        sqs = {
          orders      = { max_receive_count = 3 }
          orders-dlq  = {}
          independent = {}
        }
      }
    }
  }
  # Only the input using a reserved DLQ name should be flagged.
  expect_failures = [aws_sqs_queue.triggers["[\"Worker\",\"orders-dlq\"]"]]
}

run "rejects_duplicate_managed_names_across_handlers" {
  command = plan
  variables {
    handlers = {
      First  = { source = "./first.ts", sqs = { jobs = { managed = true, name = "shared" } } }
      Second = { source = "./second.ts", sqs = { jobs = { managed = true, name = "shared" } } }
    }
  }
  expect_failures = [aws_sqs_queue.triggers]
}

run "rejects_implicit_ownership_with_a_null_arn" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { queue_arn = null } } } }
  }
  expect_failures = [var.handlers]
}
