variable "authorizers" {
  description = "Reusable named Cognito and Lambda authorizers referenced by handlers and HTTP methods."
  type        = any
  default     = {}
  nullable    = false
  validation {
    condition = can(keys(var.authorizers)) && try(alltrue([for name, a in var.authorizers :
      can(regex("^[0-9A-Za-z_-]{1,64}$", name)) &&
      length(keys(a)) == 1 && length(setsubtract(keys(a), ["cognito", "lambda"])) == 0 &&
      ((try(a.cognito, null) != null) != (try(a.lambda, null) != null))
    ]), false)
    error_message = "Authorizers must be named objects containing exactly one cognito or lambda definition; names use 1-64 letters, digits, underscores or hyphens."
  }
  validation {
    condition = try(alltrue([for a in values(var.authorizers) : try(a.cognito, null) == null ? true : (
      length(setsubtract(keys(a.cognito), ["user_pool_arn", "client_ids", "identity_source"])) == 0 &&
      can(regex("^arn:(aws|aws-us-gov|aws-cn):cognito-idp:[a-z0-9-]+:[0-9]{12}:userpool/[a-z0-9-]+_[A-Za-z0-9]+$", a.cognito.user_pool_arn)) &&
      (var.api_gateway_v1 == null ?
        try(length(a.cognito.client_ids) > 0 && can(tolist(a.cognito.client_ids)) && alltrue([for id in a.cognito.client_ids : id == tostring(id) && trimspace(id) != ""]), false) :
      !contains(keys(a.cognito), "client_ids")) &&
      (try(a.cognito.identity_source, null) == null ? true : can(regex(var.api_gateway_v1 == null ? "^\\$request\\.(header|querystring)\\.[^ ]+$" : "^method\\.request\\.header\\.[^ ]+$", a.cognito.identity_source)))
    )]), false)
    error_message = "Cognito requires a user-pool ARN and valid identity source. V2 requires non-empty client_ids; V1 does not accept client_ids."
  }

  validation {
    condition = try(alltrue([for a in values(var.authorizers) : try(a.lambda, null) == null ? true : (
      length(setsubtract(keys(a.lambda), ["source", "runtime", "include", "timeout", "environment_variables", "policies", "inline_policies", "type", "identity_sources", "cache_ttl_seconds", "payload_format_version", "enable_simple_responses", "identity_validation_expression"])) == 0 &&
      a.lambda.source != null && a.lambda.source == tostring(a.lambda.source) && trimspace(a.lambda.source) != "" &&
      (try(a.lambda.runtime, null) == null ? true : a.lambda.runtime == tostring(a.lambda.runtime) && trimspace(a.lambda.runtime) != "") &&
      (try(a.lambda.include, null) == null ? true : can(toset(a.lambda.include)) && alltrue([
        for file in a.lambda.include : file == tostring(file) && trimspace(file) != ""
      ])) &&
      contains(var.api_gateway_v1 == null ? ["REQUEST"] : ["REQUEST", "TOKEN"], coalesce(try(a.lambda.type, null), "REQUEST")) &&
      (try(a.lambda.timeout, null) == null ? true : (a.lambda.timeout >= 1 && a.lambda.timeout <= 900 && floor(a.lambda.timeout) == a.lambda.timeout)) &&
      (try(a.lambda.cache_ttl_seconds, null) == null ? true : (a.lambda.cache_ttl_seconds >= 0 && a.lambda.cache_ttl_seconds <= 3600 && floor(a.lambda.cache_ttl_seconds) == a.lambda.cache_ttl_seconds)) &&
      (var.api_gateway_v1 != null ? !contains(keys(a.lambda), "payload_format_version") && !contains(keys(a.lambda), "enable_simple_responses") : (
        contains(["1.0", "2.0"], coalesce(try(a.lambda.payload_format_version, null), "2.0")) &&
        (coalesce(try(a.lambda.payload_format_version, null), "2.0") == "1.0" ? !coalesce(try(a.lambda.enable_simple_responses, null), false) : true)
      )) &&
      (try(a.lambda.enable_simple_responses, null) == null ? true : a.lambda.enable_simple_responses == tobool(a.lambda.enable_simple_responses)) &&
      (try(a.lambda.identity_validation_expression, null) == null ? true : var.api_gateway_v1 != null && try(a.lambda.type, "REQUEST") == "TOKEN" && can(regexall(a.lambda.identity_validation_expression, "")))
    )]), false)
    error_message = "Lambda authorizers need a source, valid timeout and cache settings, and a supported mode (V1 REQUEST/TOKEN or V2 REQUEST with payload 1.0/2.0). Simple responses require 2.0. Use a non-empty runtime string and a collection of file paths for include."
  }
  validation {
    condition = try(alltrue([for a in values(var.authorizers) : try(a.lambda, null) == null ? true : (
      (try(a.lambda.identity_sources, null) == null ? true : (
        can(tolist(a.lambda.identity_sources)) &&
        (coalesce(try(a.lambda.type, null), "REQUEST") == "TOKEN" ? length(a.lambda.identity_sources) == 1 : (length(a.lambda.identity_sources) > 0 || (var.api_gateway_v1 != null && coalesce(try(a.lambda.cache_ttl_seconds, null), 0) == 0))) &&
        alltrue([for source in a.lambda.identity_sources : can(regex(
          var.api_gateway_v1 == null ? "^\\$(request\\.(header|querystring)\\.|context\\.|stageVariables\\.)[^ ,]+$" :
        (coalesce(try(a.lambda.type, null), "REQUEST") == "TOKEN" ? "^method\\.request\\.header\\.[^ ,]+$" : "^(method\\.request\\.(header|querystring)\\.|context\\.|stageVariables\\.)[^ ,]+$"), source))])
      )) &&
      alltrue([for field in ["policies", "inline_policies", "environment_variables"] : try(a.lambda[field], null) == null ? true : alltrue([for value in values(a.lambda[field]) : value != null && can(tostring(value))])]) &&
      alltrue([for name, policy in coalesce(try(a.lambda.inline_policies, null), {}) : can(jsondecode(policy)) && can(regex("^[0-9A-Za-z_+=,.@-]{1,128}$", name)) && lower(name) != "logs"]) &&
      length(distinct([for name in keys(coalesce(try(a.lambda.inline_policies, null), {})) : lower(name)])) == length(coalesce(try(a.lambda.inline_policies, null), {})) &&
      length(setintersection(toset(keys(var.global_policies)), toset(keys(coalesce(try(a.lambda.policies, null), {}))))) == 0 &&
      length(setintersection(toset([for name in keys(var.global_inline_policies) : lower(name)]), toset([for name in keys(coalesce(try(a.lambda.inline_policies, null), {})) : lower(name)]))) == 0
    )]), false)
    error_message = "Lambda authorizer identity sources and function policies/environment must be valid; TOKEN uses one header, caching requires identity sources, and local/global policy names must not collide."
  }

}

locals {
  cognito_authorizers = {
    for name in try(keys(var.authorizers), []) : name => {
      user_pool_arn   = try(tostring(var.authorizers[name].cognito.user_pool_arn), "")
      client_ids      = try(coalesce(tolist(var.authorizers[name].cognito.client_ids), []), [])
      identity_source = try(coalesce(var.authorizers[name].cognito.identity_source, local.default_identity_source), local.default_identity_source)
      issuer = try(format("https://cognito-idp.%s.%s/%s",
        split(":", var.authorizers[name].cognito.user_pool_arn)[3],
        split(":", var.authorizers[name].cognito.user_pool_arn)[1] == "aws-cn" ? "amazonaws.com.cn" : "amazonaws.com",
        split("/", var.authorizers[name].cognito.user_pool_arn)[1]
      ), null)
    } if contains(keys(var.authorizers[name]), "cognito")
  }
  default_identity_source = var.api_gateway_v1 == null ? "$request.header.Authorization" : "method.request.header.Authorization"
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  for_each         = var.api_gateway_v1 == null ? local.cognito_authorizers : {}
  api_id           = aws_apigatewayv2_api.this[0].id
  name             = each.key
  authorizer_type  = "JWT"
  identity_sources = [each.value.identity_source]
  jwt_configuration {
    issuer   = each.value.issuer
    audience = each.value.client_ids
  }
}

resource "aws_api_gateway_authorizer" "cognito" {
  for_each        = var.api_gateway_v1 != null ? local.cognito_authorizers : {}
  rest_api_id     = aws_api_gateway_rest_api.this[0].id
  name            = each.key
  type            = "COGNITO_USER_POOLS"
  provider_arns   = [each.value.user_pool_arn]
  identity_source = each.value.identity_source
}

locals {
  lambda_authorizers = {
    for name in try(keys(var.authorizers), []) : name => {
      function_key                   = jsonencode(["authorizer", name])
      type                           = try(coalesce(var.authorizers[name].lambda.type, "REQUEST"), "REQUEST")
      identity_sources               = try(coalesce(tolist(var.authorizers[name].lambda.identity_sources), [local.default_identity_source]), [local.default_identity_source])
      cache_ttl_seconds              = try(coalesce(tonumber(var.authorizers[name].lambda.cache_ttl_seconds), 0), 0)
      payload_format_version         = var.api_gateway_v1 != null ? null : try(coalesce(var.authorizers[name].lambda.payload_format_version, "2.0"), "2.0")
      enable_simple_responses        = var.api_gateway_v1 != null ? null : try(coalesce(var.authorizers[name].lambda.enable_simple_responses, try(coalesce(var.authorizers[name].lambda.payload_format_version, "2.0"), "2.0") == "2.0"), try(coalesce(var.authorizers[name].lambda.payload_format_version, "2.0"), "2.0") == "2.0")
      identity_validation_expression = try(var.authorizers[name].lambda.identity_validation_expression, null)
    } if contains(keys(var.authorizers[name]), "lambda")
  }
  functions = merge(
    { for name, handler in local.handlers : name => merge(handler, { function_name = "${var.api_name}-${name}" }) },
    { for name, authorizer in local.lambda_authorizers : authorizer.function_key => {
      function_name         = "${var.api_name}-authorizer-${name}"
      source                = try(tostring(var.authorizers[name].lambda.source), "")
      runtime               = try(tostring(var.authorizers[name].lambda.runtime), null)
      include               = try(toset(var.authorizers[name].lambda.include), null)
      timeout               = try(tonumber(var.authorizers[name].lambda.timeout), null)
      policies              = try(coalesce(tomap(var.authorizers[name].lambda.policies), {}), {})
      inline_policies       = try(coalesce(tomap(var.authorizers[name].lambda.inline_policies), {}), {})
      environment_variables = try(coalesce(tomap(var.authorizers[name].lambda.environment_variables), {}), {})
    } }
  )
}

resource "aws_apigatewayv2_authorizer" "lambda" {
  for_each                          = var.api_gateway_v1 == null ? local.lambda_authorizers : {}
  api_id                            = aws_apigatewayv2_api.this[0].id
  name                              = each.key
  authorizer_type                   = "REQUEST"
  authorizer_uri                    = aws_lambda_function.handlers[each.value.function_key].invoke_arn
  identity_sources                  = each.value.identity_sources
  authorizer_result_ttl_in_seconds  = each.value.cache_ttl_seconds
  authorizer_payload_format_version = each.value.payload_format_version
  enable_simple_responses           = each.value.enable_simple_responses
}

resource "aws_api_gateway_authorizer" "lambda" {
  for_each                         = var.api_gateway_v1 != null ? local.lambda_authorizers : {}
  rest_api_id                      = aws_api_gateway_rest_api.this[0].id
  name                             = each.key
  type                             = each.value.type
  authorizer_uri                   = aws_lambda_function.handlers[each.value.function_key].invoke_arn
  identity_source                  = length(each.value.identity_sources) == 0 ? null : join(",", each.value.identity_sources)
  authorizer_result_ttl_in_seconds = each.value.cache_ttl_seconds
  identity_validation_expression   = each.value.identity_validation_expression
}

resource "aws_lambda_permission" "authorizers" {
  for_each      = local.lambda_authorizers
  statement_id  = "ApiGatewayAuthorizer"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handlers[each.value.function_key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = var.api_gateway_v1 != null ? "${aws_api_gateway_rest_api.this[0].execution_arn}/authorizers/${aws_api_gateway_authorizer.lambda[each.key].id}" : "${aws_apigatewayv2_api.this[0].execution_arn}/authorizers/${aws_apigatewayv2_authorizer.lambda[each.key].id}"
}
