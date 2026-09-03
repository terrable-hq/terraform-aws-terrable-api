variable "api_name" {
  description = "Name of the selected API Gateway API."
  type        = string
}

variable "tags" {
  description = "Tags to apply to taggable resources in the deployment. The terrable:deployment tag is reserved and added automatically."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = !contains(keys(var.tags), "terrable:deployment")
    error_message = "The terrable:deployment tag is reserved for Terrable's deployment grouping."
  }
}

variable "deployment_grouping_enabled" {
  description = "Add Terrable's deployment tag and create an AWS Resource Group. Disable only when the target environment cannot persist the required tag or implement Resource Groups."
  type        = bool
  default     = true
  nullable    = false
}

variable "acm_certificate" {
  description = "Optional ACM certificate configuration. Choose exactly one mode: supply an existing certificate ARN, or manage a DNS-validated certificate in a caller-selected Route53 hosted zone."
  type = object({
    existing_arn = optional(string)
    managed = optional(object({
      domain_name    = string
      hosted_zone_id = string
    }))
  })
  default = null

  validation {
    condition = var.acm_certificate == null ? true : (
      (var.acm_certificate.existing_arn != null) != (var.acm_certificate.managed != null)
    )
    error_message = "acm_certificate must set exactly one of existing_arn or managed."
  }

  validation {
    condition = var.acm_certificate == null ? true : (
      var.acm_certificate.existing_arn == null ? true :
      can(regex("^arn:[^:]+:acm:[a-z0-9-]+:[0-9]{12}:certificate/[0-9A-Za-z-]+$", var.acm_certificate.existing_arn))
    )
    error_message = "acm_certificate.existing_arn must be an ACM certificate ARN."
  }

  validation {
    condition = var.acm_certificate == null ? true : (
      var.acm_certificate.managed == null ? true : (
        trimspace(var.acm_certificate.managed.domain_name) != "" &&
        trimspace(var.acm_certificate.managed.hosted_zone_id) != ""
      )
    )
    error_message = "Managed ACM certificates require non-empty domain_name and hosted_zone_id values."
  }
}

variable "api_gateway_v1" {
  description = "Selects an API Gateway V1 REST API and configures its endpoint. PRIVATE APIs require VPC endpoint IDs and a resource policy."
  type = object({
    endpoint_type    = optional(string, "REGIONAL")
    vpc_endpoint_ids = optional(set(string), [])
    resource_policy  = optional(string)
  })
  default = null

  validation {
    condition = var.api_gateway_v1 == null ? true : contains(
      ["REGIONAL", "EDGE", "PRIVATE"],
      var.api_gateway_v1.endpoint_type
    )
    error_message = "api_gateway_v1.endpoint_type must be REGIONAL, EDGE, or PRIVATE."
  }

  validation {
    condition = var.api_gateway_v1 == null ? true : (
      var.api_gateway_v1.endpoint_type == "PRIVATE" ?
      length(var.api_gateway_v1.vpc_endpoint_ids) > 0 :
      length(var.api_gateway_v1.vpc_endpoint_ids) == 0
    )
    error_message = "api_gateway_v1.vpc_endpoint_ids must contain at least one endpoint for PRIVATE APIs and must be empty for public APIs."
  }

  validation {
    condition = var.api_gateway_v1 == null ? true : (
      var.api_gateway_v1.endpoint_type != "PRIVATE" ? true :
      var.api_gateway_v1.resource_policy != null
    )
    error_message = "PRIVATE APIs require api_gateway_v1.resource_policy."
  }

  validation {
    condition = var.api_gateway_v1 == null ? true : (
      var.api_gateway_v1.resource_policy == null ? true :
      can(jsondecode(var.api_gateway_v1.resource_policy).Statement)
    )
    error_message = "api_gateway_v1.resource_policy must be a JSON object containing Statement."
  }
}

variable "cors" {
  description = "Cross-origin resource sharing policy for the selected API. V2 applies it natively; V1 creates a root OPTIONS preflight response, while Lambda proxy handlers remain responsible for actual-response headers."
  type = object({
    allow_origins     = list(string)
    allow_methods     = optional(list(string), ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"])
    allow_headers     = optional(list(string), ["Content-Type", "X-Amz-Date", "Authorization", "X-Api-Key", "X-Amz-Security-Token"])
    expose_headers    = optional(list(string), [])
    allow_credentials = optional(bool, false)
    max_age           = optional(number, 3600)
  })
  default = null

  validation {
    condition = var.cors == null ? true : (
      length(var.cors.allow_origins) > 0 &&
      length(var.cors.allow_methods) > 0
    )
    error_message = "cors.allow_origins and cors.allow_methods must each contain at least one value."
  }

  validation {
    condition = var.cors == null ? true : alltrue([
      for method in var.cors.allow_methods :
      contains(["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT", "*"], upper(method))
    ])
    error_message = "cors.allow_methods values must be DELETE, GET, HEAD, OPTIONS, PATCH, POST, PUT, or *."
  }

  validation {
    condition = var.cors == null ? true : (
      !var.cors.allow_credentials || !contains(var.cors.allow_origins, "*")
    )
    error_message = "cors.allow_credentials cannot be true when cors.allow_origins contains *."
  }

  validation {
    condition = var.cors == null ? true : (
      var.api_gateway_v1 == null || length(distinct(var.cors.allow_origins)) == 1
    )
    error_message = "API Gateway V1 preflight responses support exactly one static CORS origin; use V2 for multiple origins."
  }

  validation {
    condition = var.cors == null ? true : (
      var.cors.max_age >= 0 && var.cors.max_age <= 86400
    )
    error_message = "cors.max_age must be between 0 and 86400 seconds."
  }

  validation {
    condition = var.cors == null ? true : (
      var.api_gateway_v1 == null ? true : alltrue(flatten([
        for handler in values(var.handlers) : [
          for method in keys(handler.http) : upper(method) != "OPTIONS"
        ]
      ]))
    )
    error_message = "API Gateway V1 handlers cannot declare OPTIONS routes when cors is configured because Terrable owns the managed preflight response."
  }
}

variable "global_policies" {
  description = "Managed IAM policy ARNs to attach to every handler execution role. Map keys identify policies in configuration."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "global_inline_policies" {
  description = "JSON IAM policy documents to add to every handler execution role. Map keys become inline policy names."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for policy in values(var.global_inline_policies) : can(jsondecode(policy))
    ])
    error_message = "Global inline policies must contain valid JSON."
  }

  validation {
    condition = (
      alltrue([
        for name in keys(var.global_inline_policies) :
        can(regex("^[0-9A-Za-z_+=,.@-]{1,128}$", name)) && lower(name) != "logs"
      ]) &&
      length(distinct([for name in keys(var.global_inline_policies) : lower(name)])) == length(var.global_inline_policies)
    )
    error_message = "Global inline policy names must be case-insensitively unique, use 1-128 IAM-compatible characters, and cannot use Terrable's reserved logs name."
  }
}

variable "global_environment_variables" {
  description = "Environment variables applied to every handler. Handler-specific values override matching global keys."
  type        = map(string)
  default     = {}
  nullable    = false
  sensitive   = true
}

variable "handlers" {
  description = "JavaScript/TypeScript handlers exporting handler, with HTTP method-to-root-path mappings, optional timeout overrides, and optional environment variables. Sources are relative to the root Terraform configuration."
  type = map(object({
    source                = string
    http                  = map(string)
    timeout               = optional(number)
    policies              = optional(map(string), {})
    inline_policies       = optional(map(string), {})
    environment_variables = optional(map(string), {})
  }))
  default = {}

  validation {
    condition = alltrue([
      for handler in values(var.handlers) :
      handler.timeout == null ? true : (
        handler.timeout >= 1 && handler.timeout <= 900 && floor(handler.timeout) == handler.timeout
      )
    ])
    error_message = "Handler timeouts must be whole seconds between 1 and 900."
  }

  validation {
    condition = alltrue([
      for handler in values(var.handlers) : alltrue([
        for method in keys(handler.http) :
        contains(["ANY", "DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"], upper(method))
      ])
    ])
    error_message = "Handler HTTP methods must be one of ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST, or PUT."
  }

  validation {
    condition = alltrue([
      for handler in values(var.handlers) : alltrue([
        for path in values(handler.http) : path == "/"
      ])
    ])
    error_message = "API Gateway V1 and V2 currently support only the root path (/)."
  }

  validation {
    condition = alltrue(flatten([
      for handler in values(var.handlers) : [
        for policy in values(handler.inline_policies) : can(jsondecode(policy))
      ]
    ]))
    error_message = "Handler inline policies must contain valid JSON."
  }

  validation {
    condition = alltrue([
      for handler in values(var.handlers) :
      alltrue([
        for name in keys(handler.inline_policies) :
        can(regex("^[0-9A-Za-z_+=,.@-]{1,128}$", name)) && lower(name) != "logs"
      ]) &&
      length(distinct([for name in keys(handler.inline_policies) : lower(name)])) == length(handler.inline_policies)
    ])
    error_message = "Handler inline policy names must be case-insensitively unique, use 1-128 IAM-compatible characters, and cannot use Terrable's reserved logs name."
  }

  validation {
    condition = alltrue([
      for handler in values(var.handlers) :
      length(setintersection(toset(keys(var.global_policies)), toset(keys(handler.policies)))) == 0
    ])
    error_message = "Global and handler managed policy keys must be distinct for each handler."
  }

  validation {
    condition = alltrue([
      for handler in values(var.handlers) :
      length(setintersection(
        toset([for name in keys(var.global_inline_policies) : lower(name)]),
        toset([for name in keys(handler.inline_policies) : lower(name)])
      )) == 0
    ])
    error_message = "Global and handler inline policy names must be distinct for each handler."
  }
}

variable "runtime" {
  description = "AWS Lambda runtime identifier applied to every handler. AWS and the AWS provider determine which values are supported."
  type        = string
  default     = "nodejs24.x"
  nullable    = false
}

variable "timeout" {
  description = "AWS Lambda timeout in seconds applied to handlers that do not set their own timeout."
  type        = number
  default     = 3
  nullable    = false

  validation {
    condition     = var.timeout >= 1 && var.timeout <= 900 && floor(var.timeout) == var.timeout
    error_message = "timeout must be a whole number of seconds between 1 and 900."
  }
}

variable "build_directory" {
  description = "Artifact output directory, absolute or relative to the root Terraform configuration. Preserve it between saved plan and apply."
  type        = string
  default     = ".terrable/build"
  nullable    = false
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention in days for every handler log group."
  type        = number
  default     = 14
  nullable    = false
}
