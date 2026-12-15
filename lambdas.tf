data "packager_bundle" "handlers" {
  for_each = local.functions

  name              = each.value.function_name
  handler           = each.value.source
  target_runtime    = coalesce(each.value.runtime, lookup(local.runtime_defaults, local.source_extensions[each.key], var.runtime))
  include           = each.value.include
  working_directory = path.root
  output_directory  = var.build_directory
}

resource "aws_iam_role" "handlers" {
  for_each = local.functions

  name                  = each.value.function_name
  force_detach_policies = true
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
  tags = local.deployment_tags
}

resource "aws_cloudwatch_log_group" "handlers" {
  for_each = local.functions

  name              = "/aws/lambda/${each.value.function_name}"
  retention_in_days = var.log_retention_days
  tags              = local.deployment_tags
}

resource "aws_iam_role_policy" "logs" {
  for_each = local.functions

  name = "logs"
  role = aws_iam_role.handlers[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.handlers[each.key].arn}:*"
    }]
  })
}

resource "aws_iam_role_policy_attachments_exclusive" "application" {
  # Keep the reconciler when the desired set becomes empty so removed inputs
  # detach cleanly. Role deletion force-detaches because destroying this
  # relationship resource alone intentionally leaves its attachments in AWS.
  for_each = local.functions

  role_name   = aws_iam_role.handlers[each.key].id
  policy_arns = toset(concat(values(var.global_policies), values(each.value.policies)))
}

locals {
  # Packager validates the selected runtime and resolves the full handler name.
  # Ignore the optional >> selector when choosing a default from the source.
  source_extensions = {
    for name, fn in local.functions : name => reverse(split(".", trimspace(split(">>", fn.source)[0])))[0]
  }
  runtime_defaults = {
    rs     = "provided.al2023"
    go     = "provided.al2023"
    py     = "python3.13"
    rb     = "ruby3.4"
    java   = "java21"
    cs     = "dotnet10"
    csproj = "dotnet10"
  }

  handler_inline_policies = merge([
    for handler_name, handler in local.functions : {
      for policy_name, policy in merge(var.global_inline_policies, handler.inline_policies) :
      jsonencode([handler_name, policy_name]) => {
        handler_name = handler_name
        policy_name  = policy_name
        policy       = policy
      }
    }
  ]...)

  handler_environment_variables = {
    for handler_name, handler in local.functions :
    handler_name => merge(var.global_environment_variables, handler.environment_variables)
  }
}

resource "aws_iam_role_policy" "application" {
  for_each = local.handler_inline_policies

  name   = each.value.policy_name
  role   = aws_iam_role.handlers[each.value.handler_name].id
  policy = each.value.policy
}

resource "aws_lambda_function" "handlers" {
  for_each = local.functions

  function_name    = each.value.function_name
  role             = aws_iam_role.handlers[each.key].arn
  filename         = data.packager_bundle.handlers[each.key].artifact_path
  source_code_hash = data.packager_bundle.handlers[each.key].base64sha256
  runtime          = data.packager_bundle.handlers[each.key].target_runtime
  handler          = data.packager_bundle.handlers[each.key].resolved_handler
  memory_size      = 128
  timeout          = coalesce(each.value.timeout, var.timeout)
  tags             = local.deployment_tags

  dynamic "environment" {
    for_each = length(nonsensitive(keys(local.handler_environment_variables[each.key]))) > 0 ? [true] : []

    content {
      variables = sensitive(local.handler_environment_variables[each.key])
    }
  }

  # Log groups and permissions must exist before the function can be invoked.
  depends_on = [
    aws_iam_role_policy.logs,
    aws_iam_role_policy.application,
    aws_iam_role_policy_attachments_exclusive.application,
  ]
}
