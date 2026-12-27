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
  description = "Cross-origin resource sharing policy for the selected API. V2 applies it natively; V1 creates OPTIONS preflight responses at the root and every declared path, while Lambda proxy handlers remain responsible for actual-response headers."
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
        for handler in values(local.handlers) : [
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
        can(regex("^[0-9A-Za-z_+=,.@-]{1,128}$", name)) && !contains(["logs", "sqs"], lower(name))
      ]) &&
      length(distinct([for name in keys(var.global_inline_policies) : lower(name)])) == length(var.global_inline_policies)
    )
    error_message = "Global inline policy names must be case-insensitively unique, use 1-128 IAM-compatible characters, and cannot use Terrable's reserved logs or sqs names."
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
  description = "Lambda definitions with root-relative Packager sources and optional >> selectors, runtime, include files, HTTP routes, authorization, SQS inputs, policies, timeout and environment variables."
  # HTTP values are deliberately heterogeneous. Keep omission distinct from null;
  # converting to optional object attributes would erase public overrides.
  type     = any
  default  = {}
  nullable = false

  validation {
    condition = try(alltrue([for handler in values(var.handlers) :
      can(keys(try(handler.sqs, {}))) && alltrue([for name, input in try(handler.sqs, {}) :
        can(regex("^[A-Za-z0-9_-]{1,80}$", name)) &&
        (!contains(keys(input), "dead_letter_queue_arn") || try(input.dead_letter_queue_arn != null, false)) &&
        (!contains(keys(input), "max_receive_count") || try(input.max_receive_count != null, false)) &&
        length(setsubtract(keys(input), ["managed", "fifo_queue", "content_based_deduplication", "deduplication_scope", "fifo_throughput_limit", "queue_arn", "name", "visibility_timeout_seconds", "dead_letter_queue_arn", "max_receive_count", "batch_size", "maximum_batching_window_in_seconds", "report_batch_item_failures", "maximum_concurrency", "enabled"])) == 0 &&
        alltrue([for field in ["managed", "fifo_queue", "content_based_deduplication", "report_batch_item_failures", "enabled"] : try(input[field], null) == null ? true : input[field] == tobool(input[field])]) &&
        alltrue([for field in ["queue_arn", "name", "dead_letter_queue_arn", "deduplication_scope", "fifo_throughput_limit"] : try(input[field], null) == null ? true : input[field] == tostring(input[field]) && trimspace(input[field]) != ""]) &&
        alltrue([for field in ["visibility_timeout_seconds", "max_receive_count", "batch_size", "maximum_batching_window_in_seconds", "maximum_concurrency"] : try(input[field], null) == null ? true : input[field] == tonumber(input[field])])
      ])
    ]), false)
    error_message = "Handler sqs must be a map of named input objects with documented fields and correctly typed settings. Input names use 1-80 letters, digits, underscores or hyphens. Omit unused dead_letter_queue_arn and max_receive_count fields instead of setting null."
  }
  validation {
    condition = try(alltrue(flatten([for handler_name, handler in var.handlers : [for input_name, input in try(handler.sqs, {}) :
      coalesce(try(input.managed, null), true) ? !contains(keys(input), "queue_arn") : try(input.queue_arn, null) != null
    ]])), false)
    error_message = "To create a queue, use orders = {} or set managed = true and omit queue_arn. To use an existing queue, set managed = false and supply queue_arn."
  }
  validation {
    condition = try(alltrue(flatten([for handler in values(var.handlers) : [for input in values(try(handler.sqs, {})) :
      coalesce(try(input.managed, null), true) || (
        try(input.name, null) == null && try(input.visibility_timeout_seconds, null) == null &&
        try(input.dead_letter_queue_arn, null) == null && try(input.max_receive_count, null) == null &&
        try(input.fifo_queue, null) == null && try(input.content_based_deduplication, null) == null &&
        try(input.deduplication_scope, null) == null && try(input.fifo_throughput_limit, null) == null
      )
    ]])), false)
    error_message = "With managed = false, configure the queue name, FIFO settings, deduplication, visibility and redrive on the existing queue itself."
  }
  validation {
    condition = try(alltrue(flatten([for handler in values(var.handlers) : [for input in values(try(handler.sqs, {})) :
      coalesce(try(input.fifo_queue, null), false) ? (
        contains(["queue", "messageGroup"], coalesce(try(input.deduplication_scope, null), "queue")) &&
        contains(["perQueue", "perMessageGroupId"], coalesce(try(input.fifo_throughput_limit, null), "perQueue")) &&
        (coalesce(try(input.fifo_throughput_limit, null), "perQueue") != "perMessageGroupId" || coalesce(try(input.deduplication_scope, null), "queue") == "messageGroup")
      ) : try(input.deduplication_scope, null) == null && try(input.fifo_throughput_limit, null) == null
    ]])), false)
    error_message = "SQS deduplication_scope (queue or messageGroup) and fifo_throughput_limit (perQueue or perMessageGroupId) are only valid for managed FIFO queues. perMessageGroupId requires deduplication_scope = messageGroup."
  }
  validation {
    condition = try(alltrue(flatten([for handler_name, handler in var.handlers : [for input_name, input in try(handler.sqs, {}) :
      try(input.queue_arn, null) == null ? true : can(regex("^arn:[^:]+:sqs:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+(\\.fifo)?$", try(input.queue_arn, null)))
    ]])), false)
    error_message = "SQS queue_arn must be an SQS queue ARN."
  }
  validation {
    condition = try(alltrue(flatten([for handler_name, handler in var.handlers : [for input_name, input in try(handler.sqs, {}) :
      coalesce(try(input.batch_size, null), 10) >= 1 && coalesce(try(input.batch_size, null), 10) <= 10000 && floor(coalesce(try(input.batch_size, null), 10)) == coalesce(try(input.batch_size, null), 10) &&
      coalesce(try(input.maximum_batching_window_in_seconds, null), 0) >= 0 && coalesce(try(input.maximum_batching_window_in_seconds, null), 0) <= 300 && floor(coalesce(try(input.maximum_batching_window_in_seconds, null), 0)) == coalesce(try(input.maximum_batching_window_in_seconds, null), 0) &&
      (coalesce(try(input.batch_size, null), 10) <= 10 || coalesce(try(input.maximum_batching_window_in_seconds, null), 0) >= 1) &&
      ((coalesce(try(input.fifo_queue, null), false) || try(endswith(try(input.queue_arn, null), ".fifo"), false)) ? coalesce(try(input.batch_size, null), 10) <= 10 && coalesce(try(input.maximum_batching_window_in_seconds, null), 0) == 0 : true) &&
      (try(input.maximum_concurrency, null) == null ? true : try(input.maximum_concurrency, null) >= 2 && try(input.maximum_concurrency, null) <= 1000 && floor(try(input.maximum_concurrency, null)) == try(input.maximum_concurrency, null))
    ]])), false)
    error_message = "SQS batch_size must be an integer from 1-10000 and batching window from 0-300; batches above 10 require a window of at least 1. FIFO requires batches at most 10 and no window. maximum_concurrency must be an integer from 2-1000."
  }
  validation {
    condition = try(alltrue(flatten([for handler_name, handler in var.handlers : [for input_name, input in try(handler.sqs, {}) : !coalesce(try(input.managed, null), true) ? true : (
      can(regex(
        coalesce(try(input.fifo_queue, null), false) ? "^[A-Za-z0-9_-]{1,75}\\.fifo$" : "^[A-Za-z0-9_-]{1,80}$",
        coalesce(try(input.name, null), "${var.api_name}-${handler_name}-${input_name}${coalesce(try(input.fifo_queue, null), false) ? ".fifo" : ""}")
      )) &&
      (try(input.max_receive_count, null) != null && try(input.dead_letter_queue_arn, null) == null ? length(coalesce(try(input.name, null), "${var.api_name}-${handler_name}-${input_name}${coalesce(try(input.fifo_queue, null), false) ? ".fifo" : ""}")) <= 76 : true) &&
      (!coalesce(try(input.content_based_deduplication, null), false) || coalesce(try(input.fifo_queue, null), false)) &&
      (try(input.visibility_timeout_seconds, null) == null ? true : (
        try(input.visibility_timeout_seconds, null) >= coalesce(try(handler.timeout, null), var.timeout) &&
        try(input.visibility_timeout_seconds, null) <= 43200 && floor(try(input.visibility_timeout_seconds, null)) == try(input.visibility_timeout_seconds, null)
      )) &&
      (try(input.dead_letter_queue_arn, null) == null ? true : can(regex(
        coalesce(try(input.fifo_queue, null), false) ? "^arn:[^:]+:sqs:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+\\.fifo$" : "^arn:[^:]+:sqs:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+$",
        try(input.dead_letter_queue_arn, null)
      ))) &&
      (try(input.max_receive_count, null) == null ? true : try(input.max_receive_count, null) >= 1 && try(input.max_receive_count, null) <= 1000 && floor(try(input.max_receive_count, null)) == try(input.max_receive_count, null))
    )]])), false)
    error_message = "Managed SQS queue names must match their type (FIFO names end in .fifo), total at most 80 characters or 76 with an automatic DLQ, and use content_based_deduplication only with FIFO. Visibility must be an integer at least the Lambda timeout and at most 43200. Dead-letter ARNs must match the source queue type; max_receive_count must be an integer from 1-1000."
  }

  validation {
    condition = try(alltrue([for name in keys(var.handlers) :
      !contains([for auth_name in keys(var.authorizers) : "authorizer-${auth_name}" if try(var.authorizers[auth_name].lambda, null) != null], name) &&
      !contains([for auth_name in keys(var.authorizers) : jsonencode(["authorizer", auth_name])], name)
    ]), false)
    error_message = "Handler names must not collide with generated authorizer function names or internal authorizer keys."
  }

  validation {
    condition = can(keys(var.handlers)) && alltrue([
      for name in try(keys(var.handlers), []) : try(
        length(setsubtract(keys(var.handlers[name]), ["source", "runtime", "include", "http", "sqs", "timeout", "policies", "inline_policies", "environment_variables", "authorizer", "scopes"])) == 0 &&
        var.handlers[name].source != null && var.handlers[name].source == tostring(var.handlers[name].source) && trimspace(var.handlers[name].source) != "" &&
        (try(var.handlers[name].runtime, null) == null ? true : var.handlers[name].runtime == tostring(var.handlers[name].runtime) && trimspace(var.handlers[name].runtime) != "") &&
        (try(var.handlers[name].include, null) == null ? true : can(toset(var.handlers[name].include)) && alltrue([
          for file in var.handlers[name].include : file == tostring(file) && trimspace(file) != ""
        ])) &&
        can(keys(try(var.handlers[name].http, {}))) &&
        (try(var.handlers[name].timeout, null) == null ? true : can(tonumber(var.handlers[name].timeout))) &&
        (try(var.handlers[name].authorizer, null) == null ? true : var.handlers[name].authorizer == tostring(var.handlers[name].authorizer)) &&
        (try(var.handlers[name].scopes, null) == null ? true : can(tolist(var.handlers[name].scopes)) && alltrue([for scope in var.handlers[name].scopes : scope != null && scope == tostring(scope) && trimspace(scope) != ""])) &&
        alltrue([for field in ["policies", "inline_policies", "environment_variables"] :
          try(var.handlers[name][field], null) == null ? true :
          alltrue([for value in values(var.handlers[name][field]) : value != null && can(tostring(value))])
        ]) &&
        alltrue([for route in values(try(var.handlers[name].http, {})) : try(
          can(tostring(route)) ? route != null && route == tostring(route) : (
            length(setsubtract(keys(route), ["path", "authorizer", "scopes"])) == 0 &&
            route.path != null && route.path == tostring(route.path) &&
            (try(route.authorizer, null) == null ? true : route.authorizer == tostring(route.authorizer)) &&
            (try(route.scopes, null) == null ? true : can(tolist(route.scopes)) && alltrue([for scope in route.scopes : scope != null && scope == tostring(scope) && trimspace(scope) != ""]))
          ), false
        )]), false
      )
    ])
    error_message = "Handlers require a source string. Use a non-empty string for runtime, a collection of file paths for include, and only documented handler and route fields."
  }
  validation {
    condition = try(
      length(flatten([for handler in values(var.handlers) : [for method, route in try(handler.http, {}) : "${upper(method)} ${try(route.path, route)}"]])) ==
    length(distinct(flatten([for handler in values(var.handlers) : [for method, route in try(handler.http, {}) : "${upper(method)} ${try(route.path, route)}"]]))), false)
    error_message = "Each normalized HTTP method/path must be declared exactly once."
  }
  validation {
    condition = try(alltrue([for h in values(var.handlers) :
      (try(h.authorizer, null) == null ? true : contains(keys(var.authorizers), h.authorizer)) &&
      (try(length(h.scopes), 0) == 0 ? true : try(var.authorizers[h.authorizer].cognito, null) != null) &&
      alltrue([for r in values(try(h.http, {})) :
        (try(r.authorizer, null) == null ? true : contains(keys(var.authorizers), r.authorizer)) &&
        (try(length(r.scopes), 0) == 0 ? true : try(var.authorizers[try(r.authorizer, h.authorizer)].cognito, null) != null)
      ])
    ]), false)
    error_message = "Authorizer references must exist; non-empty scopes require a Cognito authorizer."
  }
  validation {
    condition     = try(alltrue([for h in values(var.handlers) : try(h.timeout, null) == null ? true : (h.timeout >= 1 && h.timeout <= 900 && floor(h.timeout) == h.timeout)]), false)
    error_message = "Handler timeouts must be whole seconds between 1 and 900."
  }
  validation {
    condition     = try(alltrue(flatten([for h in values(var.handlers) : [for m in keys(try(h.http, {})) : contains(["ANY", "DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"], upper(m))]])), false)
    error_message = "Handler HTTP methods must be one of ANY, DELETE, GET, HEAD, OPTIONS, PATCH, POST, or PUT."
  }
  validation {
    condition = try(var.api_gateway_v1 == null || alltrue(flatten([for handler in values(var.handlers) : [for route in values(try(handler.http, {})) :
      length(split("/", trimprefix(try(route.path, route), "/"))) <= 16 && !strcontains(try(route.path, route), "~")
    ]])), false)
    error_message = "REST V1 paths support at most 16 segments and do not support literal tilde (~) characters."
  }
  validation {
    condition = try(var.api_gateway_v1 == null || (
      length(distinct(flatten([for handler in values(var.handlers) : [for route in values(try(handler.http, {})) : [
        for index, segment in split("/", trimprefix(try(route.path, route), "/")) :
        jsonencode([join("/", slice(split("/", trimprefix(try(route.path, route), "/")), 0, index)), segment]) if startswith(segment, "{")
        ]]]))) == length(distinct(flatten([for handler in values(var.handlers) : [for route in values(try(handler.http, {})) : [
        for index, segment in split("/", trimprefix(try(route.path, route), "/")) :
        join("/", slice(split("/", trimprefix(try(route.path, route), "/")), 0, index)) if startswith(segment, "{")
      ]]])))
    ), false)
    error_message = "REST V1 permits only one parameter child per parent resource: use the same parameter name across methods and descendant paths, and do not mix named and greedy parameter siblings."
  }
  validation {
    condition = try(alltrue([for path in flatten([for handler in values(var.handlers) : [for route in values(try(handler.http, {})) : try(route.path, route)]]) :
      can(regex("^(/|(/([A-Za-z0-9._~-]+|[{][A-Za-z0-9_]+[}]))*(/([A-Za-z0-9._~-]+|[{][A-Za-z0-9_]+[+]?[}])))$", path)) &&
      alltrue([for segment in split("/", path) : !contains([".", ".."], segment)]) &&
      length(regexall("[{]([A-Za-z0-9_]+)[+]?[}]", path)) == length(distinct(regexall("[{]([A-Za-z0-9_]+)[+]?[}]", path)))
    ]), false)
    error_message = "HTTP paths must be / or slash-separated URL-unreserved literal segments, whole {name} parameters, and an optional terminal {name+}. Parameter names use letters, digits and underscores and must be unique within a path. Empty, trailing, repeated, dot, query, fragment, encoded and wildcard segments are not supported."
  }
  validation {
    condition = try(
      length(flatten([for handler in values(var.handlers) : [for method in keys(try(handler.http, {})) : method]])) ==
      length(distinct(flatten([for handler in values(var.handlers) : [for method, route in try(handler.http, {}) :
        "${upper(method)} ${replace(try(route.path, route), "/[{][A-Za-z0-9_]+/", "{")}"
    ]]))), false)
    error_message = "HTTP routes with the same normalized method must have distinct matching paths; renaming a path parameter does not create a different route."
  }
  validation {
    condition     = try(alltrue(flatten([for h in values(var.handlers) : [for policy in values(coalesce(try(h.inline_policies, null), {})) : can(jsondecode(policy))]])), false)
    error_message = "Handler inline policies must contain valid JSON."
  }
  validation {
    condition = try(alltrue([for h in values(var.handlers) :
      alltrue([for name in keys(coalesce(try(h.inline_policies, null), {})) : can(regex("^[0-9A-Za-z_+=,.@-]{1,128}$", name)) && !contains(["logs", "sqs"], lower(name))]) &&
      length(distinct([for name in keys(coalesce(try(h.inline_policies, null), {})) : lower(name)])) == length(coalesce(try(h.inline_policies, null), {}))
    ]), false)
    error_message = "Handler inline policy names must be case-insensitively unique, use 1-128 IAM-compatible characters, and cannot use Terrable's reserved logs or sqs names."
  }
  validation {
    condition     = try(alltrue([for h in values(var.handlers) : length(setintersection(toset(keys(var.global_policies)), toset(keys(coalesce(try(h.policies, null), {}))))) == 0]), false)
    error_message = "Global and handler managed policy keys must be distinct for each handler."
  }
  validation {
    condition     = try(alltrue([for h in values(var.handlers) : length(setintersection(toset([for name in keys(var.global_inline_policies) : lower(name)]), toset([for name in keys(coalesce(try(h.inline_policies, null), {})) : lower(name)]))) == 0]), false)
    error_message = "Global and handler inline policy names must be distinct for each handler."
  }
}

variable "runtime" {
  description = "Default AWS Lambda runtime for JavaScript and TypeScript. Per-function runtime settings override source-based defaults."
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
