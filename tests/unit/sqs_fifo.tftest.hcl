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
run "managed_fifo_queue_and_dlq" {
  command = apply
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { fifo_queue = true, content_based_deduplication = true, max_receive_count = 4 } } } }
  }
  assert {
    condition = (
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].fifo_queue &&
      aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].content_based_deduplication &&
      output.sqs.Worker.Jobs.queue_name == "sqs-test-Worker-Jobs.fifo" &&
      aws_sqs_queue.dead_letters[jsonencode(["Worker", "Jobs"])].fifo_queue &&
      output.sqs.Worker.Jobs.dead_letter_queue.name == "sqs-test-Worker-Jobs-dlq.fifo" &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].redrive_policy).deadLetterTargetArn == output.sqs.Worker.Jobs.dead_letter_queue.arn &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].redrive_policy).maxReceiveCount == 4 &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].event_source_arn == output.sqs.Worker.Jobs.queue_arn &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].batch_size == 10 &&
      aws_lambda_event_source_mapping.sqs[jsonencode(["Worker", "Jobs"])].maximum_batching_window_in_seconds == 0
    )
    error_message = "Managed FIFO queues must expose correctly named FIFO source/DLQ resources and a valid mapping."
  }
}
run "custom_fifo_name_and_existing_fifo_dlq" {
  command = apply
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, name = "custom.fifo", dead_letter_queue_arn = "arn:aws:sqs:us-east-1:123456789012:failed.fifo" } } } }
  }
  assert {
    condition = (
      output.sqs.Worker.Jobs.queue_name == "custom.fifo" &&
      !aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].content_based_deduplication &&
      length(aws_sqs_queue.dead_letters) == 0 &&
      !output.sqs.Worker.Jobs.dead_letter_queue.managed &&
      jsondecode(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].redrive_policy).deadLetterTargetArn == "arn:aws:sqs:us-east-1:123456789012:failed.fifo"
    )
    error_message = "Custom FIFO names and caller-owned FIFO DLQs must work with explicit message deduplication by default."
  }
}
run "rejects_managed_fifo_large_batch" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, batch_size = 11, maximum_batching_window_in_seconds = 1 } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_managed_fifo_window" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, maximum_batching_window_in_seconds = 1 } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_fifo_name_without_suffix" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, name = "jobs" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_standard_name_with_fifo_suffix" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, name = "jobs.fifo" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_fifo_with_standard_dlq" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, dead_letter_queue_arn = "arn:aws:sqs:us-east-1:123456789012:failed" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_standard_with_fifo_dlq" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, dead_letter_queue_arn = "arn:aws:sqs:us-east-1:123456789012:failed.fifo" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_standard_deduplication" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, content_based_deduplication = true } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_existing_fifo_creation_flag" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", fifo_queue = true } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_existing_fifo_deduplication" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", content_based_deduplication = true } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_fifo_string_boolean" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = "true" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_deduplication_string_boolean" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, content_based_deduplication = "true" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_fifo_name_too_long" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, name = "${join("", [for i in range(76) : "x"])}.fifo" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_fifo_dlq_name_too_long" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, max_receive_count = 5, name = "${join("", [for i in range(72) : "x"])}.fifo" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_generated_fifo_name_too_long" {
  command = plan
  variables {
    api_name = join("", [for i in range(64) : "x"])
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_generated_fifo_dlq_name_too_long" {
  command = plan
  variables {
    api_name = join("", [for i in range(60) : "x"])
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, max_receive_count = 5 } } } }
  }
  expect_failures = [var.handlers]
}
run "accepts_maximum_fifo_name" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, name = "${join("", [for i in range(75) : "x"])}.fifo" } } } }
  }
  assert {
    condition     = length(aws_sqs_queue.triggers[jsonencode(["Worker", "Jobs"])].name) == 80
    error_message = "FIFO queue names must allow exactly 80 characters including suffixes."
  }
}
run "accepts_maximum_fifo_dlq_name" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, name = "${join("", [for i in range(71) : "x"])}.fifo", max_receive_count = 5 } } } }
  }
  assert {
    condition     = length(aws_sqs_queue.dead_letters[jsonencode(["Worker", "Jobs"])].name) == 80
    error_message = "FIFO queue names must allow exactly 80 characters including suffixes."
  }
}

run "rejects_explicit_fifo_name_colliding_with_generated_dlq" {
  command = plan
  variables {
    handlers = {
      Worker = {
        source = "./worker.ts"
        sqs = {
          orders = { managed = true, name = "orders.fifo", fifo_queue = true, max_receive_count = 3 }
          other  = { managed = true, name = "orders-dlq.fifo", fifo_queue = true }
        }
      }
    }
  }
  expect_failures = [aws_sqs_queue.triggers]
}
