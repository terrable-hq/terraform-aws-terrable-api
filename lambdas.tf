locals {
  lambda_handlers = var.api_gateway_v1 == null ? {} : var.handlers
}

data "packager_bundle" "handlers" {
  for_each = local.lambda_handlers

  name              = "${var.api_name}-${each.key}"
  entrypoint        = each.value.source
  working_directory = path.root
  output_directory  = var.build_directory
}

resource "aws_iam_role" "handlers" {
  for_each = local.lambda_handlers

  name = "${var.api_name}-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_cloudwatch_log_group" "handlers" {
  for_each = local.lambda_handlers

  name              = "/aws/lambda/${var.api_name}-${each.key}"
  retention_in_days = 14
}

resource "aws_iam_role_policy" "logs" {
  for_each = local.lambda_handlers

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

resource "aws_lambda_function" "handlers" {
  for_each = local.lambda_handlers

  function_name    = "${var.api_name}-${each.key}"
  role             = aws_iam_role.handlers[each.key].arn
  filename         = data.packager_bundle.handlers[each.key].artifact_path
  source_code_hash = data.packager_bundle.handlers[each.key].base64sha256
  runtime          = "nodejs22.x"
  handler          = "index.handler"
  memory_size      = 128
  timeout          = 3

  # Log groups and permissions must exist before the function can be invoked.
  depends_on = [aws_iam_role_policy.logs]
}
