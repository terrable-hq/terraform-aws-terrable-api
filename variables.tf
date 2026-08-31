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

variable "handlers" {
  description = "JavaScript/TypeScript handlers exporting handler, with HTTP method-to-root-path mappings for V1 or V2. Sources are relative to the root Terraform configuration."
  type = map(object({
    source = string
    http   = map(string)
  }))
  default = {}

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
}

variable "runtime" {
  description = "AWS Lambda runtime identifier applied to every handler. AWS and the AWS provider determine which values are supported."
  type        = string
  default     = "nodejs24.x"
  nullable    = false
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
