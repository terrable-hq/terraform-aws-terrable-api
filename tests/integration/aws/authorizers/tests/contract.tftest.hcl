mock_provider "aws" {}
variables {
  region   = "us-east-1"
  api_name = "terrable-auth-contract"
}
run "plans_disposable_aws_acceptance_fixture" {
  command = plan
  assert {
    condition     = length(module.subject) == 2 && length(aws_cognito_user_pool_client.client) == 3
    error_message = "The AWS fixture must exercise both APIs and distinct valid/wrong-client/wrong-issuer identities."
  }
}
