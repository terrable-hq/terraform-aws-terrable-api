variable "sqs_triggers" {
  description = "Named SQS event sources referencing handlers. Set exactly one of queue (managed) or queue_arn (existing)."
  type = map(object({
    handler   = string
    queue_arn = optional(string)
    queue = optional(object({
      name                       = optional(string)
      visibility_timeout_seconds = optional(number)
      dead_letter_queue_arn      = optional(string)
      max_receive_count          = optional(number, 5)
    }))
    batch_size                         = optional(number, 10)
    maximum_batching_window_in_seconds = optional(number, 0)
    report_batch_item_failures         = optional(bool, false)
    maximum_concurrency                = optional(number)
    enabled                            = optional(bool, true)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([for trigger in values(var.sqs_triggers) :
      (trigger.queue != null) != (trigger.queue_arn != null)
    ])
    error_message = "Each SQS trigger must set exactly one of queue or queue_arn."
  }
  validation {
    condition     = alltrue([for trigger in values(var.sqs_triggers) : contains(keys(var.handlers), trigger.handler)])
    error_message = "Each SQS trigger must reference an existing handler."
  }
  validation {
    condition = alltrue([for trigger in values(var.sqs_triggers) :
      trigger.queue_arn == null ? true : can(regex("^arn:[^:]+:sqs:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+(\\.fifo)?$", trigger.queue_arn))
    ])
    error_message = "queue_arn must be an SQS queue ARN."
  }
  validation {
    condition = alltrue([for trigger in values(var.sqs_triggers) :
      trigger.batch_size >= 1 && trigger.batch_size <= 10000 && floor(trigger.batch_size) == trigger.batch_size &&
      trigger.maximum_batching_window_in_seconds >= 0 && trigger.maximum_batching_window_in_seconds <= 300 && floor(trigger.maximum_batching_window_in_seconds) == trigger.maximum_batching_window_in_seconds &&
      (trigger.batch_size <= 10 || trigger.maximum_batching_window_in_seconds >= 1) &&
      (try(endswith(trigger.queue_arn, ".fifo"), false) ? trigger.batch_size <= 10 && trigger.maximum_batching_window_in_seconds == 0 : true)
    ])
    error_message = "SQS batch_size must be an integer from 1-10000 and batching window from 0-300; batches above 10 require a window of at least 1. FIFO queues require batches at most 10 and no batching window."
  }
  validation {
    condition = alltrue([for trigger in values(var.sqs_triggers) :
      trigger.maximum_concurrency == null ? true : trigger.maximum_concurrency >= 2 && trigger.maximum_concurrency <= 1000 && floor(trigger.maximum_concurrency) == trigger.maximum_concurrency
    ])
    error_message = "maximum_concurrency must be an integer from 2-1000."
  }
  validation {
    condition = alltrue([for name, trigger in var.sqs_triggers : trigger.queue == null ? true : (
      can(regex("^[A-Za-z0-9_-]{1,80}$", coalesce(trigger.queue.name, "${var.api_name}-${name}"))) &&
      (trigger.queue.visibility_timeout_seconds == null ? true : (
        trigger.queue.visibility_timeout_seconds >= coalesce(try(var.handlers[trigger.handler].timeout, null), var.timeout) &&
        trigger.queue.visibility_timeout_seconds <= 43200 && floor(trigger.queue.visibility_timeout_seconds) == trigger.queue.visibility_timeout_seconds
      )) &&
      (trigger.queue.dead_letter_queue_arn == null ? true : can(regex("^arn:[^:]+:sqs:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+$", trigger.queue.dead_letter_queue_arn))) &&
      trigger.queue.max_receive_count >= 1 && trigger.queue.max_receive_count <= 1000 && floor(trigger.queue.max_receive_count) == trigger.queue.max_receive_count
    )])
    error_message = "Managed queues require a standard queue name (1-80 letters, digits, underscores or hyphens), integer visibility at least the Lambda timeout and at most 43200, a standard SQS dead-letter ARN if supplied, and integer max_receive_count from 1-1000."
  }
}

locals {
  sqs_queue_arns = {
    for name, trigger in var.sqs_triggers : name => (
      trigger.queue != null ? aws_sqs_queue.triggers[name].arn : trigger.queue_arn
    )
  }
  sqs_handlers = {
    for name, handler in local.handlers : name => [
      for key, trigger in var.sqs_triggers : local.sqs_queue_arns[key] if trigger.handler == name
    ] if contains([for trigger in values(var.sqs_triggers) : trigger.handler], name)
  }
}

resource "aws_sqs_queue" "triggers" {
  for_each = { for name, trigger in var.sqs_triggers : name => trigger if trigger.queue != null }

  name = coalesce(each.value.queue.name, "${var.api_name}-${each.key}")
  visibility_timeout_seconds = coalesce(
    each.value.queue.visibility_timeout_seconds,
    6 * coalesce(try(local.handlers[each.value.handler].timeout, null), var.timeout) + each.value.maximum_batching_window_in_seconds
  )
  sqs_managed_sse_enabled = true
  redrive_policy = each.value.queue.dead_letter_queue_arn == null ? null : jsonencode({
    deadLetterTargetArn = each.value.queue.dead_letter_queue_arn
    maxReceiveCount     = each.value.queue.max_receive_count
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
  for_each = var.sqs_triggers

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

output "sqs_queue_arns" {
  description = "Queue ARN by trigger name, including caller-owned queues."
  value       = local.sqs_queue_arns
}

output "sqs_queue_urls" {
  description = "Queue URL by trigger name for module-managed queues."
  value       = { for name, queue in aws_sqs_queue.triggers : name => queue.url }
}

output "sqs_event_source_mapping_ids" {
  description = "Lambda event-source mapping UUID by trigger name."
  value       = { for name, mapping in aws_lambda_event_source_mapping.sqs : name => mapping.uuid }
}
