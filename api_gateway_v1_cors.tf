# Root preflight resources remain in main.tf for upgrade compatibility.
resource "aws_api_gateway_method" "nested_cors_preflight" {
  for_each = local.api_gateway_v1_cors_paths

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = local.api_gateway_v1_resource_ids[each.key]
  http_method   = "OPTIONS"
  authorization = "NONE"
}

resource "aws_api_gateway_method_response" "nested_cors_preflight" {
  for_each = local.api_gateway_v1_cors_paths

  rest_api_id         = aws_api_gateway_rest_api.this[0].id
  resource_id         = local.api_gateway_v1_resource_ids[each.key]
  http_method         = aws_api_gateway_method.nested_cors_preflight[each.key].http_method
  status_code         = "200"
  response_parameters = local.cors_preflight_response_parameters
}

resource "aws_api_gateway_integration" "nested_cors_preflight" {
  for_each = local.api_gateway_v1_cors_paths

  rest_api_id          = aws_api_gateway_rest_api.this[0].id
  resource_id          = local.api_gateway_v1_resource_ids[each.key]
  http_method          = aws_api_gateway_method.nested_cors_preflight[each.key].http_method
  type                 = "MOCK"
  passthrough_behavior = "NEVER"
  content_handling     = "CONVERT_TO_TEXT"

  request_templates = {
    "application/json" = jsonencode({ statusCode = 200 })
  }
}

resource "aws_api_gateway_integration_response" "nested_cors_preflight" {
  for_each = local.api_gateway_v1_cors_paths

  rest_api_id         = aws_api_gateway_rest_api.this[0].id
  resource_id         = local.api_gateway_v1_resource_ids[each.key]
  http_method         = aws_api_gateway_method.nested_cors_preflight[each.key].http_method
  status_code         = aws_api_gateway_method_response.nested_cors_preflight[each.key].status_code
  content_handling    = "CONVERT_TO_TEXT"
  response_parameters = local.cors_preflight_integration_response_parameters

  depends_on = [aws_api_gateway_integration.nested_cors_preflight]
}
