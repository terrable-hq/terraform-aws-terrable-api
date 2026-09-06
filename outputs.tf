output "api_id" {
  description = "ID of the selected API Gateway API."
  value = var.api_gateway_v1 != null ? (
    aws_api_gateway_rest_api.this[0].id
  ) : aws_apigatewayv2_api.this[0].id
}

output "api_endpoint" {
  description = "V1 default stage URL (null without routes), or the V2 API endpoint (callable when routes exist)."
  value = var.api_gateway_v1 != null ? (
    one(aws_api_gateway_stage.this[*].invoke_url)
  ) : aws_apigatewayv2_api.this[0].api_endpoint
}

output "execution_arn" {
  description = "Execution ARN of the selected API Gateway API."
  value = var.api_gateway_v1 != null ? (
    aws_api_gateway_rest_api.this[0].execution_arn
  ) : aws_apigatewayv2_api.this[0].execution_arn
}

output "acm_certificate_arn" {
  description = "ARN of the validated managed ACM certificate or the caller-supplied existing certificate; null when certificate configuration is omitted."
  value = var.acm_certificate == null ? null : (
    var.acm_certificate.existing_arn != null ?
    var.acm_certificate.existing_arn :
    aws_acm_certificate_validation.this[0].certificate_arn
  )
}

output "acm_certificate_domain_name" {
  description = "Domain name of the managed ACM certificate; null for existing certificates and when certificate configuration is omitted."
  value       = try(var.acm_certificate.managed.domain_name, null)
}

output "resource_group_name" {
  description = "Name of the AWS Resource Group containing the deployment's supported resources."
  value       = one(aws_resourcegroups_group.this[*].name)
}

output "resource_group_arn" {
  description = "ARN of the AWS Resource Group containing the deployment's supported resources."
  value       = one(aws_resourcegroups_group.this[*].arn)
}

locals {
  function_resources = {
    for key, function in aws_lambda_function.handlers : key => {
      function_name  = function.function_name
      function_arn   = function.arn
      invoke_arn     = function.invoke_arn
      role_name      = aws_iam_role.handlers[key].name
      role_arn       = aws_iam_role.handlers[key].arn
      log_group_name = aws_cloudwatch_log_group.handlers[key].name
      log_group_arn  = aws_cloudwatch_log_group.handlers[key].arn
    }
  }
}

output "handlers" {
  description = "Lambda function, execution role and log group identifiers keyed by handler name."
  value       = { for name in keys(local.handlers) : name => local.function_resources[name] }
}

output "authorizers" {
  description = "API authorizer IDs keyed by authorizer name, with function/role/log identifiers for Lambda authorizers and a null function for Cognito authorizers."
  value = {
    for name, authorizer in merge(
      aws_api_gateway_authorizer.cognito,
      aws_api_gateway_authorizer.lambda,
      aws_apigatewayv2_authorizer.cognito,
      aws_apigatewayv2_authorizer.lambda
      ) : name => {
      id       = authorizer.id
      function = contains(keys(local.lambda_authorizers), name) ? local.function_resources[local.lambda_authorizers[name].function_key] : null
    }
  }
}

output "lambda_version_retention" {
  description = "Deployment-scoped input for scripts/prune-lambda-versions.py after a successful apply; empty when retention is disabled."
  value = var.retain_function_versions == null ? [] : [
    for function in aws_lambda_function.handlers : {
      function_arn     = function.arn
      deployed_version = function.version
      retain           = var.retain_function_versions
    }
  ]
}
