mock_provider "aws" {}
mock_provider "packager" {}

variables {
  api_name = "authorization-inputs"
  authorizers = {
    Customers = { cognito = { user_pool_arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_customers", client_ids = ["web"] } }
    Staff     = { lambda = { source = "./Staff.ts" } }
  }
  handlers = {
    Account = {
      source     = "./Account.ts"
      authorizer = "Customers"
      scopes     = ["account/read"]
      http = {
        GET    = "/"
        POST   = { path = "/", scopes = ["account/write"] }
        DELETE = { path = "/", authorizer = "Staff" }
        HEAD   = { path = "/", authorizer = null }
        PUT    = { path = "/", authorizer = "Customers" }
        PATCH  = { path = "/", scopes = null }
      }
    }
    Public = { source = "./Public.ts", http = { OPTIONS = "/" } }
  }
}

run "resolves_mixed_routes_and_handler_defaults" {
  command = plan
  assert {
    condition = (
      local.http_routes["GET /"].authorizer == "Customers" &&
      toset(local.http_routes["GET /"].scopes) == toset(["account/read"]) &&
      toset(local.http_routes["POST /"].scopes) == toset(["account/write"]) &&
      local.http_routes["DELETE /"].authorizer == "Staff" &&
      length(local.http_routes["DELETE /"].scopes) == 0 &&
      local.http_routes["HEAD /"].authorizer == null &&
      length(local.http_routes["HEAD /"].scopes) == 0 &&
      toset(local.http_routes["PUT /"].scopes) == toset(["account/read"]) &&
      length(local.http_routes["PATCH /"].scopes) == 0 &&
      local.http_routes["OPTIONS /"].authorizer == null
    )
    error_message = "Mixed HTTP forms must distinguish inheritance, replacement, changed authorizers and explicit public routes."
  }
}

run "rejects_unknown_authorizers" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", http = { GET = { path = "/", authorizer = "missing" } } } } }
  expect_failures = [var.handlers]
}
run "rejects_public_scopes" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", http = { GET = { path = "/", authorizer = null, scopes = ["read"] } } } } }
  expect_failures = [var.handlers]
}
run "rejects_lambda_scopes" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", authorizer = "Staff", scopes = ["read"], http = { GET = "/" } } } }
  expect_failures = [var.handlers]
}
run "rejects_duplicate_normalized_methods" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", http = { GET = "/", get = "/" } } } }
  expect_failures = [var.handlers]
}
run "rejects_unknown_route_fields" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", http = { GET = { path = "/", autorizer = "Customers" } } } } }
  expect_failures = [var.handlers]
}
run "rejects_unknown_handler_fields" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", authorisation = "Customers", http = { GET = "/" } } } }
  expect_failures = [var.handlers]
}
run "rejects_malformed_http" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", http = ["/"] } } }
  expect_failures = [var.handlers]
}
run "rejects_scope_objects_instead_of_lists" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", authorizer = "Customers", http = { GET = { path = "/", scopes = { read = "account/read" } } } } } }
  expect_failures = [var.handlers]
}
run "accepts_sensitive_local_environment_values" {
  command = plan
  variables { handlers = { A = { source = "./A.ts", environment_variables = { SECRET = sensitive("fixture-only") }, http = { GET = "/" } } } }
  assert {
    condition     = issensitive(aws_lambda_function.handlers["A"].environment[0].variables)
    error_message = "Sensitive local environment values must remain redacted without contaminating resource identities."
  }
}
