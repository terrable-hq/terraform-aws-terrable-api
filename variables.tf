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
  description = "Selects an API Gateway V1 REST API when set."
  type        = object({})
  default     = null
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

variable "build_directory" {
  description = "Artifact output directory, absolute or relative to the root Terraform configuration. Preserve it between saved plan and apply."
  type        = string
  default     = ".terrable/build"
  nullable    = false
}
