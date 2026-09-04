variable "custom_domain" {
  description = "Optional public API custom domain: manage a domain using acm_certificate, or map an existing domain by name. base_path is a single optional path segment."
  type = object({
    managed       = optional(object({ domain_name = string }))
    existing_name = optional(string)
    base_path     = optional(string)
  })
  default = null

  validation {
    condition     = var.custom_domain == null ? true : ((var.custom_domain.managed != null) != (var.custom_domain.existing_name != null))
    error_message = "custom_domain must set exactly one of managed or existing_name."
  }
  validation {
    condition = var.custom_domain == null ? true : alltrue([
      for name in [try(var.custom_domain.managed.domain_name, null), var.custom_domain.existing_name] :
      name == null ? true : can(regex("^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\\.[A-Za-z]{2,}$", name))
    ])
    error_message = "Custom domain names must be DNS names without a scheme, path, or surrounding whitespace."
  }
  validation {
    condition     = var.custom_domain == null ? true : (var.custom_domain.managed == null ? true : var.acm_certificate != null)
    error_message = "A managed custom domain requires acm_certificate."
  }
  validation {
    condition     = var.custom_domain == null ? true : try(var.api_gateway_v1.endpoint_type, "REGIONAL") != "PRIVATE"
    error_message = "Custom domains currently support public APIs only; PRIVATE REST APIs are incompatible."
  }
  validation {
    condition     = var.custom_domain == null ? true : anytrue([for handler in values(var.handlers) : length(handler.http) > 0])
    error_message = "A custom domain requires at least one HTTP route so a stage exists to map."
  }
  validation {
    condition     = var.custom_domain == null ? true : (var.custom_domain.base_path == null ? true : can(regex("^[A-Za-z0-9$_.+!*'()-]{1,300}$", var.custom_domain.base_path)))
    error_message = "custom_domain.base_path must be a non-empty single path segment (at most 300 characters), without slashes; omit it for the root mapping."
  }
}

locals {
  domain_managed         = try(var.custom_domain.managed, null) != null
  domain_existing        = var.custom_domain == null ? false : var.custom_domain.managed == null
  domain_name            = var.custom_domain == null ? null : (local.domain_managed ? var.custom_domain.managed.domain_name : var.custom_domain.existing_name)
  domain_endpoint_type   = try(var.api_gateway_v1.endpoint_type, "REGIONAL")
  domain_certificate_arn = var.acm_certificate == null ? null : (var.acm_certificate.existing_arn != null ? var.acm_certificate.existing_arn : aws_acm_certificate_validation.this[0].certificate_arn)
}

data "aws_region" "custom_domain" {
  count = local.domain_managed ? 1 : 0
}

resource "aws_api_gateway_domain_name" "this" {
  count                    = local.domain_managed && var.api_gateway_v1 != null ? 1 : 0
  domain_name              = local.domain_name
  regional_certificate_arn = local.domain_endpoint_type == "REGIONAL" ? local.domain_certificate_arn : null
  certificate_arn          = local.domain_endpoint_type == "EDGE" ? local.domain_certificate_arn : null
  security_policy          = "TLS_1_2"
  endpoint_configuration { types = [local.domain_endpoint_type] }
  tags = local.deployment_tags
  lifecycle {
    precondition {
      condition     = local.domain_certificate_arn == null ? true : split(":", local.domain_certificate_arn)[3] == (local.domain_endpoint_type == "EDGE" ? "us-east-1" : data.aws_region.custom_domain[0].region)
      error_message = "The custom domain certificate must be in us-east-1 for EDGE, or in the API provider Region for REGIONAL."
    }
  }
}

resource "aws_apigatewayv2_domain_name" "this" {
  count       = local.domain_managed && var.api_gateway_v1 == null ? 1 : 0
  domain_name = local.domain_name
  domain_name_configuration {
    certificate_arn = local.domain_certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
  tags = local.deployment_tags
  lifecycle {
    precondition {
      condition     = local.domain_certificate_arn == null ? true : split(":", local.domain_certificate_arn)[3] == data.aws_region.custom_domain[0].region
      error_message = "HTTP API custom domain certificates must be in the API provider Region."
    }
  }
}

# Public Regional domains are shared by the REST and HTTP API control planes.
# The AWS provider exposes this lookup only through its REST API data source.
data "aws_api_gateway_domain_name" "existing" {
  count       = local.domain_existing ? 1 : 0
  domain_name = local.domain_name
  lifecycle {
    postcondition {
      condition     = var.api_gateway_v1 != null ? !contains(self.endpoint_configuration[0].types, "PRIVATE") : (contains(self.endpoint_configuration[0].types, "REGIONAL") && self.security_policy == "TLS_1_2")
      error_message = "Existing domains must be public; HTTP API mappings require a REGIONAL domain with TLS_1_2."
    }
  }
}

resource "aws_api_gateway_base_path_mapping" "this" {
  count       = var.custom_domain != null && var.api_gateway_v1 != null && length(local.http_routes) > 0 ? 1 : 0
  domain_name = local.domain_managed ? aws_api_gateway_domain_name.this[0].domain_name : data.aws_api_gateway_domain_name.existing[0].domain_name
  api_id      = aws_api_gateway_rest_api.this[0].id
  stage_name  = aws_api_gateway_stage.this[0].stage_name
  base_path   = var.custom_domain.base_path
}

resource "aws_apigatewayv2_api_mapping" "this" {
  count           = var.custom_domain != null && var.api_gateway_v1 == null && length(local.http_routes) > 0 ? 1 : 0
  domain_name     = local.domain_managed ? aws_apigatewayv2_domain_name.this[0].domain_name : data.aws_api_gateway_domain_name.existing[0].domain_name
  api_id          = aws_apigatewayv2_api.this[0].id
  stage           = aws_apigatewayv2_stage.this[0].name
  api_mapping_key = var.custom_domain.base_path
}

locals {
  rest_domain = one(concat(
    [for domain in data.aws_api_gateway_domain_name.existing : {
      endpoint_configuration = domain.endpoint_configuration
      cloudfront_domain_name = domain.cloudfront_domain_name
      cloudfront_zone_id     = domain.cloudfront_zone_id
      regional_domain_name   = domain.regional_domain_name
      regional_zone_id       = domain.regional_zone_id
    }],
    [for domain in aws_api_gateway_domain_name.this : {
      endpoint_configuration = domain.endpoint_configuration
      cloudfront_domain_name = domain.cloudfront_domain_name
      cloudfront_zone_id     = domain.cloudfront_zone_id
      regional_domain_name   = domain.regional_domain_name
      regional_zone_id       = domain.regional_zone_id
    }]
  ))
  rest_domain_edge = local.rest_domain == null ? false : contains(local.rest_domain.endpoint_configuration[0].types, "EDGE")
  domain_target    = local.domain_managed && var.api_gateway_v1 == null ? aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].target_domain_name : (local.rest_domain == null ? null : (local.rest_domain_edge ? local.rest_domain.cloudfront_domain_name : local.rest_domain.regional_domain_name))
  domain_zone_id   = local.domain_managed && var.api_gateway_v1 == null ? aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].hosted_zone_id : (local.rest_domain == null ? null : (local.rest_domain_edge ? local.rest_domain.cloudfront_zone_id : local.rest_domain.regional_zone_id))
}

output "custom_domain" {
  description = "Custom domain name, DNS alias target and hosted zone ID, and mapped HTTPS URL; null when omitted. DNS records remain caller-owned."
  value = var.custom_domain == null ? null : {
    domain_name        = local.domain_name
    target_domain_name = local.domain_target
    hosted_zone_id     = local.domain_zone_id
    url                = "https://${local.domain_name}${var.custom_domain.base_path == null ? "" : "/${var.custom_domain.base_path}"}"
  }
  depends_on = [aws_api_gateway_base_path_mapping.this, aws_apigatewayv2_api_mapping.this]
}
