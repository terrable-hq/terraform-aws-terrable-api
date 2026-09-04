terraform {
  required_version = ">= 1.15.0, < 2.0.0"
  backend "local" { path = "/state/terraform.tfstate" }
  required_providers { aws = { source = "hashicorp/aws", version = ">= 6.0" } }
}
variable "region" { type = string }
variable "api_name" { type = string }
variable "public_delete" { default = false }
provider "aws" { region = var.region }

# These identities belong to the disposable consumer fixture, never the module.
resource "aws_cognito_user_pool" "pool" {
  for_each = toset(["primary", "foreign"])
  name     = "${var.api_name}-${each.key}"
}
resource "aws_cognito_resource_server" "account" {
  for_each     = aws_cognito_user_pool.pool
  user_pool_id = each.value.id
  identifier   = "account"
  name         = "Account"
  scope {
    scope_name        = "read"
    scope_description = "Read accounts"
  }
  scope {
    scope_name        = "write"
    scope_description = "Write accounts"
  }
}
resource "aws_cognito_user_pool_domain" "domain" {
  for_each     = aws_cognito_user_pool.pool
  user_pool_id = each.value.id
  domain       = "${var.api_name}-${each.key}"
}
resource "aws_cognito_user_pool_client" "client" {
  for_each                             = { web = "primary", other = "primary", foreign = "foreign" }
  name                                 = each.key
  user_pool_id                         = aws_cognito_user_pool.pool[each.value].id
  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_scopes                 = aws_cognito_resource_server.account[each.value].scope_identifiers
  supported_identity_providers         = ["COGNITO"]
}
module "subject" {
  for_each           = toset(["v1", "v2"])
  source             = "../../../.."
  api_name           = "${var.api_name}-${each.key}"
  api_gateway_v1     = each.key == "v1" ? {} : null
  build_directory    = "/state/build"
  log_retention_days = 1
  authorizers = {
    Customers = { cognito = merge(
      { user_pool_arn = aws_cognito_user_pool.pool["primary"].arn },
      each.key == "v1" ? {} : { client_ids = [aws_cognito_user_pool_client.client["web"].id] }
    ) }
    Request = { lambda = { source = "${path.module}/Auth.ts" } }
    Policy = { lambda = merge(
      { source = "${path.module}/Auth.ts", environment_variables = { POLICY_RESPONSE = "true" } },
      each.key == "v1" ? { type = "TOKEN" } : { payload_format_version = "1.0" }
    ) }
    Cached = { lambda = {
      source            = "${path.module}/Auth.ts"
      cache_ttl_seconds = 60
      identity_sources  = each.key == "v1" ? ["method.request.header.Authorization", "context.httpMethod"] : ["$request.header.Authorization", "$context.routeKey"]
    } }
  }
  handlers = {
    Account = {
      source     = "${path.module}/Account.ts"
      authorizer = "Customers"
      scopes     = ["account/read"]
      http = {
        GET    = "/"
        POST   = { path = "/", authorizer = "Request" }
        PUT    = { path = "/", authorizer = "Policy" }
        PATCH  = { path = "/", authorizer = "Cached" }
        DELETE = { path = "/", authorizer = var.public_delete ? null : "Customers" }
        HEAD   = { path = "/", authorizer = null }
      }
    }
  }
}
output "verification" {
  sensitive = true
  value = {
    public_delete = var.public_delete
    apis          = { for version, api in module.subject : version => { id = api.api_id, endpoint = api.api_endpoint } }
    pool_arn      = aws_cognito_user_pool.pool["primary"].arn
    clients = { for name, client in aws_cognito_user_pool_client.client : name => {
      id             = client.id
      secret         = client.client_secret
      token_endpoint = "https://${aws_cognito_user_pool_domain.domain[name == "foreign" ? "foreign" : "primary"].domain}.auth.${var.region}.amazoncognito.com/oauth2/token"
    } }
  }
}
