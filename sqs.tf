locals {
  sqs_triggers = merge([
    for handler_name, handler in local.handlers : {
      for input_name, input in handler.sqs : jsonencode([handler_name, input_name]) => merge(input, {
        # Ownership follows configured fields, never an apply-time ARN value.
        manage_dead_letter_queue = input.managed && contains(keys(var.handlers[handler_name].sqs[input_name]), "max_receive_count") && !contains(keys(var.handlers[handler_name].sqs[input_name]), "dead_letter_queue_arn")
        handler                  = handler_name
        input_name               = input_name
        queue_name               = coalesce(input.name, "${var.api_name}-${handler_name}-${input_name}${input.fifo_queue ? ".fifo" : ""}")
      })
    }
  ]...)

  sqs_dead_letter_names = {
    for key, trigger in local.sqs_triggers : key => (
      trigger.fifo_queue ? "${trimsuffix(trigger.queue_name, ".fifo")}-dlq.fifo" : "${trigger.queue_name}-dlq"
    ) if trigger.manage_dead_letter_queue
  }
  sqs_managed_names = concat(
    [for trigger in values(local.sqs_triggers) : trigger.queue_name if trigger.managed],
    values(local.sqs_dead_letter_names)
  )
  sqs_name_uses = { for name in local.sqs_managed_names : name => name... }

  sqs_queue_arns = {
    for name, trigger in local.sqs_triggers : name => (
      trigger.managed ? aws_sqs_queue.triggers[name].arn : trigger.queue_arn
    )
  }
  sqs_dead_letter_arns = {
    for key, trigger in local.sqs_triggers : key => (
      trigger.manage_dead_letter_queue ?
      aws_sqs_queue.dead_letters[key].arn : trigger.dead_letter_queue_arn
    )
  }
  sqs_handlers = {
    for name, handler in local.handlers : name => [
      for key, trigger in local.sqs_triggers : local.sqs_queue_arns[key] if trigger.handler == name
    ] if contains([for trigger in values(local.sqs_triggers) : trigger.handler], name)
  }
}

resource "aws_sqs_queue" "triggers" {
  for_each = { for name, trigger in local.sqs_triggers : name => trigger if trigger.managed }

  lifecycle {
    precondition {
      condition     = length(local.sqs_name_uses[each.value.queue_name]) == 1
      error_message = "handlers.${each.value.handler}.sqs.${each.value.input_name} uses '${each.value.queue_name}', which conflicts with another managed queue or automatic dead-letter queue. Rename the input or specify a unique name."
    }
  }

  name                        = each.value.queue_name
  fifo_queue                  = each.value.fifo_queue
  content_based_deduplication = each.value.fifo_queue ? each.value.content_based_deduplication : null
  deduplication_scope         = each.value.fifo_queue ? each.value.deduplication_scope : null
  fifo_throughput_limit       = each.value.fifo_queue ? each.value.fifo_throughput_limit : null
  visibility_timeout_seconds = coalesce(
    each.value.visibility_timeout_seconds,
    6 * coalesce(try(local.handlers[each.value.handler].timeout, null), var.timeout) + each.value.maximum_batching_window_in_seconds
  )
  sqs_managed_sse_enabled = true
  redrive_policy = local.sqs_dead_letter_arns[each.key] == null ? null : jsonencode({
    deadLetterTargetArn = local.sqs_dead_letter_arns[each.key]
    maxReceiveCount     = coalesce(each.value.max_receive_count, 5)
  })
  tags = local.deployment_tags
}

resource "aws_iam_role_policy" "sqs" {
  for_each = local.sqs_handlers

  name = "sqs"
  role = aws_iam_role.handlers[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
      Resource = distinct(each.value)
    }]
  })
}

resource "aws_lambda_event_source_mapping" "sqs" {
  for_each = local.sqs_triggers

  event_source_arn                   = local.sqs_queue_arns[each.key]
  function_name                      = aws_lambda_function.handlers[each.value.handler].arn
  enabled                            = each.value.enabled
  batch_size                         = each.value.batch_size
  maximum_batching_window_in_seconds = each.value.maximum_batching_window_in_seconds
  function_response_types            = each.value.report_batch_item_failures ? ["ReportBatchItemFailures"] : []

  dynamic "scaling_config" {
    for_each = each.value.maximum_concurrency == null ? [] : [each.value.maximum_concurrency]
    content {
      maximum_concurrency = scaling_config.value
    }
  }
  tags       = local.deployment_tags
  depends_on = [aws_iam_role_policy.sqs]
}


resource "aws_sqs_queue" "dead_letters" {
  for_each = {
    for key, trigger in local.sqs_triggers : key => trigger
    if trigger.manage_dead_letter_queue
  }

  name                        = local.sqs_dead_letter_names[each.key]
  fifo_queue                  = each.value.fifo_queue
  content_based_deduplication = each.value.fifo_queue ? each.value.content_based_deduplication : null
  deduplication_scope         = each.value.fifo_queue ? each.value.deduplication_scope : null
  fifo_throughput_limit       = each.value.fifo_queue ? each.value.fifo_throughput_limit : null
  message_retention_seconds   = 1209600
  sqs_managed_sse_enabled     = true
  tags                        = local.deployment_tags
}

output "sqs" {
  description = "Queue and event-source identifiers keyed by handler and SQS input name. URLs are null for caller-owned queues; dead_letter_queue describes only redrive configured by this module."
  value = {
    for handler_name, handler in local.handlers : handler_name => {
      for input_name, input in handler.sqs : input_name => {
        managed                  = input.managed
        queue_arn                = local.sqs_queue_arns[jsonencode([handler_name, input_name])]
        queue_name               = input.managed ? aws_sqs_queue.triggers[jsonencode([handler_name, input_name])].name : try(split(":", input.queue_arn)[5], null)
        queue_url                = input.managed ? aws_sqs_queue.triggers[jsonencode([handler_name, input_name])].url : null
        event_source_mapping_id  = aws_lambda_event_source_mapping.sqs[jsonencode([handler_name, input_name])].uuid
        event_source_mapping_arn = aws_lambda_event_source_mapping.sqs[jsonencode([handler_name, input_name])].arn
        dead_letter_queue = local.sqs_dead_letter_arns[jsonencode([handler_name, input_name])] == null ? null : {
          managed = local.sqs_triggers[jsonencode([handler_name, input_name])].manage_dead_letter_queue
          arn     = local.sqs_dead_letter_arns[jsonencode([handler_name, input_name])]
          url     = local.sqs_triggers[jsonencode([handler_name, input_name])].manage_dead_letter_queue ? aws_sqs_queue.dead_letters[jsonencode([handler_name, input_name])].url : null
          name    = local.sqs_triggers[jsonencode([handler_name, input_name])].manage_dead_letter_queue ? aws_sqs_queue.dead_letters[jsonencode([handler_name, input_name])].name : try(split(":", input.dead_letter_queue_arn)[5], null)
        }
      }
    } if length(handler.sqs) > 0
  }
}
