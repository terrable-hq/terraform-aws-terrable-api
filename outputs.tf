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
