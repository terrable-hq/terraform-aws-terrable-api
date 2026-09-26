terraform {
  required_version = ">= 1.15.0, < 2.0.0"
  backend "local" {
    path = "/state/terraform.tfstate"
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

variable "region" { type = string }
variable "api_name" { type = string }
provider "aws" { region = var.region }

variable "updated" {
  type    = bool
  default = false
}

module "subject" {
  source                      = "../../../.."
  api_name                    = var.api_name
  api_gateway_v1              = { endpoint_type = "REGIONAL" }
  build_directory             = "/state/build"
  log_retention_days          = 1
  deployment_grouping_enabled = false
  cors = {
    allow_origins     = ["https://app.example"]
    allow_methods     = ["GET", "POST", "PATCH", "DELETE", "OPTIONS"]
    allow_headers     = ["content-type", "x-request-id"]
    expose_headers    = ["x-request-id"]
    allow_credentials = true
    max_age           = 7200
  }
  handlers = {
    Root = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "root" }
      http                  = { GET = "/" }
    }
    Threads = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "threads" }
      http                  = { GET = "/threads", POST = "/threads" }
    }
    Thread = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "thread" }
      http                  = { GET = "/threads/{id}" }
    }
    Message = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "message" }
      http                  = { GET = { path = "/threads/{id}/messages/{messageId}" } }
    }
    Latest = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "latest" }
      http                  = { GET = "/threads/latest" }
    }
    Files = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "files" }
      http                  = { GET = "/files/{proxy+}" }
    }
    Any = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "any" }
      http                  = { ANY = "/echo/{id}" }
    }
    Explicit = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "explicit" }
      http                  = { get = "/echo/{id}" }
    }
    Mutable = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "mutable" }
      http                  = { DELETE = var.updated ? "/threads/{id}/archive" : "/threads/{id}/obsolete" }
    }
    Rename = {
      source                = "${path.module}/../../floci/rest_paths/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "rename" }
      http = {
        GET  = var.updated ? "/rename/{new}" : "/rename/{old}"
        POST = var.updated ? "/rename/{new}/child" : "/rename/{old}/child"
      }
    }
  }
}

output "api_id" {
  value = module.subject.api_id
}

output "api_endpoint" {
  value = module.subject.api_endpoint
}
