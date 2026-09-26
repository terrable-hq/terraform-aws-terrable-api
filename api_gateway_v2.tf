# HTTP API routing and deployment. Lambda packaging, IAM and logs are shared
# with REST APIs in lambdas.tf; main.tf owns API selection and route declarations.
resource "aws_apigatewayv2_integration" "handlers" {
  for_each = {
    for name, handler in local.handlers : name => handler
    if var.api_gateway_v1 == null && length(handler.http) > 0
  }

  api_id                 = aws_apigatewayv2_api.this[0].id
  integration_type       = "AWS_PROXY"
  integration_method     = "POST"
  integration_uri        = aws_lambda_function.handlers[each.key].invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "routes" {
  for_each = local.api_gateway_v2_routes

  api_id               = aws_apigatewayv2_api.this[0].id
  route_key            = each.key
  authorization_type   = each.value.authorizer == null ? "NONE" : (contains(keys(local.cognito_authorizers), each.value.authorizer) ? "JWT" : "CUSTOM")
  authorizer_id        = try(aws_apigatewayv2_authorizer.cognito[each.value.authorizer].id, aws_apigatewayv2_authorizer.lambda[each.value.authorizer].id, null)
  authorization_scopes = length(each.value.scopes) == 0 ? null : each.value.scopes
  target               = "integrations/${aws_apigatewayv2_integration.handlers[each.value.handler].id}"
}

resource "aws_lambda_permission" "v2_routes" {
  for_each = local.api_gateway_v2_routes

  statement_id  = each.value.path == "/" ? "ApiGatewayV2-${each.value.method}" : "ApiGatewayV2-${each.value.method}-${substr(sha256(each.value.path), 0, 32)}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handlers[each.value.handler].function_name
  principal     = "apigateway.amazonaws.com"
  # Retain literal path segments; named and greedy parameters need ARN wildcards.
  # IAM wildcards can span slashes. API Gateway still owns route matching.
  source_arn = "${aws_apigatewayv2_api.this[0].execution_arn}/$default/${each.value.method == "ANY" ? "*" : each.value.method}/${trimprefix(replace(each.value.path, "/[{][^}]+[}]/", "*"), "/")}"
}

resource "aws_apigatewayv2_stage" "this" {
  count = length(local.api_gateway_v2_routes) > 0 ? 1 : 0

  api_id      = aws_apigatewayv2_api.this[0].id
  name        = "$default"
  auto_deploy = true
  tags        = local.deployment_tags

  # Publish only after routes and invoke permissions exist.
  depends_on = [aws_lambda_permission.authorizers, aws_apigatewayv2_route.routes, aws_lambda_permission.v2_routes]
}
