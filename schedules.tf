variable "schedules" {
  description = "Named EventBridge scheduled rules, independent of HTTP routes. Each references a handler and accepts a rate/cron expression, enablement and optional JSON input."
  type = map(object({
    handler    = string
    expression = string
    enabled    = optional(bool, true)
    input      = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for schedule in values(var.schedules) : contains(keys(local.handlers), schedule.handler)])
    error_message = "Each schedule must reference an existing handler."
  }
  validation {
    condition = alltrue([for schedule in values(var.schedules) :
      can(regex("^rate\\((1 (minute|hour|day)|([2-9]|[1-9][0-9]+) (minutes|hours|days))\\)$", schedule.expression)) ||
      can(regex("^cron\\([^\\s]+( [^\\s]+){5}\\)$", schedule.expression))
    ])
    error_message = "Schedules require a positive rate expression with matching units, or a six-field EventBridge cron expression. AWS validates cron field semantics."
  }
  validation {
    condition     = alltrue([for schedule in values(var.schedules) : schedule.input == null ? true : can(jsondecode(schedule.input))])
    error_message = "Schedule input must be valid JSON when supplied."
  }
  validation {
    condition     = alltrue([for name in keys(var.schedules) : can(regex("^[0-9A-Za-z_.-]{1,64}$", name))])
    error_message = "Schedule names must use 1-64 letters, digits, underscores, dots or hyphens."
  }
}

resource "aws_cloudwatch_event_rule" "schedules" {
  for_each = var.schedules

  # AWS names are limited to 64 characters. Include the deployment and full key
  # in the digest so truncating the readable prefix cannot introduce collisions.
  name                = "${substr(each.key, 0, 30)}-${substr(sha256(jsonencode([var.api_name, each.key])), 0, 32)}"
  schedule_expression = each.value.expression
  state               = each.value.enabled ? "ENABLED" : "DISABLED"
  tags                = local.deployment_tags
}

resource "aws_lambda_permission" "schedules" {
  for_each = var.schedules

  statement_id  = "Schedule-${sha256(each.key)}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handlers[each.value.handler].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.schedules[each.key].arn
}

resource "aws_cloudwatch_event_target" "schedules" {
  for_each = var.schedules

  rule      = aws_cloudwatch_event_rule.schedules[each.key].name
  target_id = "lambda"
  arn       = aws_lambda_function.handlers[each.value.handler].arn
  input     = each.value.input

  depends_on = [aws_lambda_permission.schedules]
}

output "schedule_rule_names" {
  description = "EventBridge rule names keyed by schedule name."
  value       = { for name, rule in aws_cloudwatch_event_rule.schedules : name => rule.name }
}
