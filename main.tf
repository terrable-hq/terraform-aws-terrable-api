locals {
  deployment_tag_key = "terrable:deployment"
  deployment_tags = var.deployment_grouping_enabled ? merge(var.tags, {
    (local.deployment_tag_key) = var.api_name
  }) : var.tags

  # REST parameter names can be updated in place. Keep method/integration keys
  # stable too, so a rename cannot create and delete the same physical method.
  api_gateway_v1_route_groups = {
    for route in values(local.http_routes) : "${route.method} ${replace(route.path, "/[{][^}]+[}]/", "{}")}" => route... if var.api_gateway_v1 != null
  }
  api_gateway_v1_routes = { for key, routes in local.api_gateway_v1_route_groups : key => routes[0] }
  api_gateway_v2_routes = var.api_gateway_v1 == null ? local.http_routes : {}

  api_gateway_v1_deployment_routes = {
    for key, integration in aws_api_gateway_integration.routes : key => merge({
      rest_api_id             = integration.rest_api_id
      resource_id             = integration.resource_id
      http_method             = integration.http_method
      authorization           = aws_api_gateway_method.routes[key].authorization
      integration_http_method = integration.integration_http_method
      type                    = integration.type
      uri                     = integration.uri
      }, { for field, value in {
        authorizer               = local.api_gateway_v1_routes[key].authorizer
        scopes                   = local.api_gateway_v1_routes[key].scopes
        authorizer_configuration = try(local.cognito_authorizers[local.api_gateway_v1_routes[key].authorizer], local.lambda_authorizers[local.api_gateway_v1_routes[key].authorizer], null)
      } : field => value if local.api_gateway_v1_routes[key].authorizer != null },
      # A parameter rename keeps resource IDs but still needs a fresh snapshot.
      # Omit this field for root routes to preserve existing deployment hashes.
    local.api_gateway_v1_routes[key].path == "/" ? {} : { path = local.api_gateway_v1_routes[key].path })
  }

  cors = var.cors == null ? null : {
    allow_origins     = distinct(var.cors.allow_origins)
    allow_methods     = distinct([for method in var.cors.allow_methods : upper(method)])
    allow_headers     = distinct(var.cors.allow_headers)
    expose_headers    = distinct(var.cors.expose_headers)
    allow_credentials = var.cors.allow_credentials
    max_age           = var.cors.max_age
  }

  cors_preflight_response_parameters = local.cors == null ? {} : merge(
    {
      "method.response.header.Access-Control-Allow-Headers" = true
      "method.response.header.Access-Control-Allow-Methods" = true
      "method.response.header.Access-Control-Allow-Origin"  = true
      "method.response.header.Access-Control-Max-Age"       = true
    },
    local.cors.allow_credentials ? {
      "method.response.header.Access-Control-Allow-Credentials" = true
    } : {},
    length(local.cors.expose_headers) > 0 ? {
      "method.response.header.Access-Control-Expose-Headers" = true
    } : {}
  )

  cors_preflight_integration_response_parameters = local.cors == null ? {} : merge(
    {
      "method.response.header.Access-Control-Allow-Headers" = "'${join(",", local.cors.allow_headers)}'"
      "method.response.header.Access-Control-Allow-Methods" = "'${join(",", local.cors.allow_methods)}'"
      "method.response.header.Access-Control-Allow-Origin"  = "'${local.cors.allow_origins[0]}'"
      "method.response.header.Access-Control-Max-Age"       = "'${local.cors.max_age}'"
    },
    local.cors.allow_credentials ? {
      "method.response.header.Access-Control-Allow-Credentials" = "'true'"
    } : {},
    length(local.cors.expose_headers) > 0 ? {
      "method.response.header.Access-Control-Expose-Headers" = "'${join(",", local.cors.expose_headers)}'"
    } : {}
  )
}

moved {
  from = aws_apigatewayv2_api.this
  to   = aws_apigatewayv2_api.this[0]
}

resource "aws_apigatewayv2_api" "this" {
  count = var.api_gateway_v1 == null ? 1 : 0

  name          = var.api_name
  protocol_type = "HTTP"
  tags          = local.deployment_tags

  dynamic "cors_configuration" {
    for_each = local.cors == null ? [] : [local.cors]

    content {
      allow_origins     = cors_configuration.value.allow_origins
      allow_methods     = cors_configuration.value.allow_methods
      allow_headers     = cors_configuration.value.allow_headers
      expose_headers    = cors_configuration.value.expose_headers
      allow_credentials = cors_configuration.value.allow_credentials
      max_age           = cors_configuration.value.max_age
    }
  }
}

resource "aws_api_gateway_rest_api" "this" {
  count = var.api_gateway_v1 != null ? 1 : 0

  name   = var.api_name
  policy = var.api_gateway_v1.resource_policy
  tags   = local.deployment_tags

  endpoint_configuration {
    types            = [var.api_gateway_v1.endpoint_type]
    vpc_endpoint_ids = var.api_gateway_v1.endpoint_type == "PRIVATE" ? var.api_gateway_v1.vpc_endpoint_ids : null
    # AWS supports only dual-stack addressing for private REST APIs.
    ip_address_type = var.api_gateway_v1.endpoint_type == "PRIVATE" ? "dualstack" : null
  }
}

resource "aws_api_gateway_integration" "routes" {
  for_each = local.api_gateway_v1_routes

  rest_api_id             = aws_api_gateway_method.routes[each.key].rest_api_id
  resource_id             = aws_api_gateway_method.routes[each.key].resource_id
  http_method             = aws_api_gateway_method.routes[each.key].http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.handlers[each.value.handler].invoke_arn
}

resource "aws_lambda_permission" "routes" {
  for_each = local.api_gateway_v1_routes

  statement_id  = each.value.path == "/" ? "ApiGateway-${each.value.method}" : "ApiGateway-${each.value.method}-${substr(sha256(each.value.path), 0, 32)}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handlers[each.value.handler].function_name
  principal     = "apigateway.amazonaws.com"
  # Retain literal path segments. API Gateway owns parameter matching; IAM
  # wildcards can span slashes and do not replace route authorization.
  source_arn = "${aws_api_gateway_rest_api.this[0].execution_arn}/default/${each.value.method == "ANY" ? "*" : each.value.method}/${trimprefix(replace(each.value.path, "/[{][^}]+[}]/", "*"), "/")}"
}

resource "aws_api_gateway_deployment" "this" {
  count = length(local.api_gateway_v1_routes) > 0 || (var.api_gateway_v1 != null && local.cors != null) ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  # REST deployments are snapshots: route edits must produce a fresh deployment,
  # including reassigning a method to a different handler without changing its ID.
  # Hash only configured fields; computed metadata can settle during refresh and
  # must not cause a replacement immediately after a successful deployment.
  triggers = {
    redeployment = sha1(local.cors == null ? jsonencode(local.api_gateway_v1_deployment_routes) : jsonencode({
      routes = local.api_gateway_v1_deployment_routes
      cors   = local.cors
    }))
  }

  depends_on = [aws_lambda_permission.authorizers, aws_lambda_permission.routes, aws_api_gateway_integration_response.cors_preflight, aws_api_gateway_integration_response.nested_cors_preflight]

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "this" {
  count = length(local.api_gateway_v1_routes) > 0 || (var.api_gateway_v1 != null && local.cors != null) ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  deployment_id = aws_api_gateway_deployment.this[0].id
  stage_name    = "default"
  tags          = local.deployment_tags
}

resource "aws_api_gateway_method" "routes" {
  for_each = local.api_gateway_v1_routes

  rest_api_id          = aws_api_gateway_rest_api.this[0].id
  resource_id          = local.api_gateway_v1_resource_ids[replace(each.value.path, "/[{][^}]+[}]/", "{}")]
  http_method          = each.value.method
  authorization        = each.value.authorizer == null ? "NONE" : (contains(keys(local.cognito_authorizers), each.value.authorizer) ? "COGNITO_USER_POOLS" : "CUSTOM")
  authorizer_id        = try(aws_api_gateway_authorizer.cognito[each.value.authorizer].id, aws_api_gateway_authorizer.lambda[each.value.authorizer].id, null)
  authorization_scopes = length(each.value.scopes) == 0 ? null : each.value.scopes
}

resource "aws_api_gateway_method" "cors_preflight" {
  count = var.api_gateway_v1 != null && local.cors != null ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

resource "aws_api_gateway_method_response" "cors_preflight" {
  count = var.api_gateway_v1 != null && local.cors != null ? 1 : 0

  rest_api_id         = aws_api_gateway_rest_api.this[0].id
  resource_id         = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method         = aws_api_gateway_method.cors_preflight[0].http_method
  status_code         = "200"
  response_parameters = local.cors_preflight_response_parameters
}

resource "aws_api_gateway_integration" "cors_preflight" {
  count = var.api_gateway_v1 != null && local.cors != null ? 1 : 0

  rest_api_id          = aws_api_gateway_rest_api.this[0].id
  resource_id          = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method          = aws_api_gateway_method.cors_preflight[0].http_method
  type                 = "MOCK"
  passthrough_behavior = "NEVER"
  content_handling     = "CONVERT_TO_TEXT"

  request_templates = {
    "application/json" = jsonencode({ statusCode = 200 })
  }
}

resource "aws_api_gateway_integration_response" "cors_preflight" {
  count = var.api_gateway_v1 != null && local.cors != null ? 1 : 0

  rest_api_id         = aws_api_gateway_rest_api.this[0].id
  resource_id         = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method         = aws_api_gateway_method.cors_preflight[0].http_method
  status_code         = aws_api_gateway_method_response.cors_preflight[0].status_code
  content_handling    = "CONVERT_TO_TEXT"
  response_parameters = local.cors_preflight_integration_response_parameters

  depends_on = [aws_api_gateway_integration.cors_preflight]
}
