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

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  endpoints {
    apigateway     = "http://floci:4566"
    apigatewayv2   = "http://floci:4566"
    cloudwatchlogs = "http://floci:4566"
    iam            = "http://floci:4566"
    lambda         = "http://floci:4566"
  }
}

variable "updated" {
  type    = bool
  default = false
}

# Floci 1.7.0 ignores UpdateResource patches. The native AWS fixture exercises
# parameter renames while this fixture still proves actual path removal/addition.
variable "rename_parameters" {
  type    = bool
  default = false
}

module "subject" {
  source                      = "../../../.."
  api_name                    = "terrable-floci-rest-paths"
  api_gateway_v1              = { endpoint_type = "REGIONAL" }
  build_directory             = "/state/build"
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
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "root" }
      http                  = { GET = "/" }
    }
    Threads = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "threads" }
      http                  = { GET = "/threads", POST = "/threads" }
    }
    Thread = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "thread" }
      http                  = { GET = "/threads/{id}" }
    }
    Message = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "message" }
      http                  = { GET = { path = "/threads/{id}/messages/{messageId}" } }
    }
    Latest = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "latest" }
      http                  = { GET = "/threads/latest" }
    }
    Files = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "files" }
      http                  = { GET = "/files/{proxy+}" }
    }
    Any = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "any" }
      http                  = { ANY = "/echo/{id}" }
    }
    Explicit = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "explicit" }
      http                  = { get = "/echo/{id}" }
    }
    Mutable = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "mutable" }
      http                  = { DELETE = var.updated ? "/threads/{id}/archive" : "/threads/{id}/obsolete" }
    }
    Rename = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "rename" }
      http = {
        GET  = var.updated && var.rename_parameters ? "/rename/{new}" : "/rename/{old}"
        POST = var.updated && var.rename_parameters ? "/rename/{new}/child" : "/rename/{old}/child"
      }
    }
  }
}

output "api_id" {
  value = module.subject.api_id
}
