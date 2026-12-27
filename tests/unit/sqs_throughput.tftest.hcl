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
run "managed_fifo_throughput_modes" {
  command = plan
  variables {
    handlers = {
      Worker = {
        source = "./worker.ts"
        sqs = {
          Default = { managed = true, fifo_queue = true, max_receive_count = 5 }
          High    = { managed = true, fifo_queue = true, max_receive_count = 5, deduplication_scope = "messageGroup", fifo_throughput_limit = "perMessageGroupId" }
          Group   = { managed = true, fifo_queue = true, max_receive_count = 5, deduplication_scope = "messageGroup" }
          Queue   = { managed = true, fifo_queue = true, max_receive_count = 5, deduplication_scope = "queue", fifo_throughput_limit = "perQueue" }
          Null    = { managed = true, fifo_queue = true, max_receive_count = 5, deduplication_scope = null, fifo_throughput_limit = null }
        }
      }
    }
  }
  assert {
    condition = alltrue([for name in ["Default", "High", "Group", "Queue", "Null"] : (
      aws_sqs_queue.triggers[jsonencode(["Worker", name])].deduplication_scope == (contains(["High", "Group"], name) ? "messageGroup" : "queue") &&
      aws_sqs_queue.triggers[jsonencode(["Worker", name])].fifo_throughput_limit == (name == "High" ? "perMessageGroupId" : "perQueue") &&
      aws_sqs_queue.dead_letters[jsonencode(["Worker", name])].deduplication_scope == aws_sqs_queue.triggers[jsonencode(["Worker", name])].deduplication_scope &&
      aws_sqs_queue.dead_letters[jsonencode(["Worker", name])].fifo_throughput_limit == aws_sqs_queue.triggers[jsonencode(["Worker", name])].fifo_throughput_limit
    )])
    error_message = "FIFO source queues and automatic DLQs must support valid throughput combinations and retain queue/perQueue defaults."
  }
}
run "rejects_high_throughput_without_group_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, fifo_throughput_limit = "perMessageGroupId" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_high_throughput_with_queue_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, deduplication_scope = "queue", fifo_throughput_limit = "perMessageGroupId" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_unknown_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, deduplication_scope = "MessageGroup" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_unknown_throughput" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, fifo_throughput_limit = "perMessage" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_blank_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, deduplication_scope = "" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_non_string_throughput" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_queue = true, fifo_throughput_limit = 1 } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_standard_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, deduplication_scope = "queue" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_standard_throughput" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = true, fifo_throughput_limit = "perQueue" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_existing_scope" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", deduplication_scope = "messageGroup" } } } }
  }
  expect_failures = [var.handlers]
}
run "rejects_existing_throughput" {
  command = plan
  variables {
    handlers = { Worker = { source = "./worker.ts", sqs = { Jobs = { managed = false, queue_arn = "arn:aws:sqs:us-east-1:123456789012:jobs.fifo", fifo_throughput_limit = "perQueue" } } } }
  }
  expect_failures = [var.handlers]
}
