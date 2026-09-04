mock_provider "aws" {
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/handler" } }
  mock_resource "aws_api_gateway_rest_api" { defaults = { execution_arn = "arn:aws:execute-api:eu-west-2:123456789012:rest-api" } }
  mock_resource "aws_apigatewayv2_api" { defaults = { execution_arn = "arn:aws:execute-api:eu-west-2:123456789012:http-api" } }

  mock_data "aws_region" { defaults = { region = "eu-west-2" } }
  mock_data "aws_api_gateway_domain_name" {
    defaults = {
      endpoint_configuration = [{ types = ["REGIONAL"], ip_address_type = "ipv4" }]
      security_policy        = "TLS_1_2"
      regional_domain_name   = "target.execute-api.eu-west-2.amazonaws.com"
      regional_zone_id       = "ZREGIONAL"
    }
  }
}
mock_provider "packager" {}
variables {
  api_name = "domain-test"
  handlers = { hello = { source = "hello.js", http = { GET = "/" } } }
}
run "disabled_by_default" {
  command = plan
  assert {
    condition     = output.custom_domain == null
    error_message = "Custom domains must be opt-in."
  }
}
run "managed_http_domain" {
  command = apply
  variables {
    custom_domain   = { managed = { domain_name = "api.example.com" }, base_path = "service" }
    acm_certificate = { existing_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/existing" }
  }
  assert {
    condition     = aws_apigatewayv2_domain_name.this[0].domain_name == "api.example.com" && aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].certificate_arn == var.acm_certificate.existing_arn && aws_apigatewayv2_api_mapping.this[0].api_mapping_key == "service" && aws_apigatewayv2_api_mapping.this[0].stage == "$default" && output.custom_domain.url == "https://api.example.com/service"
    error_message = "HTTP domains must use the certificate and map the default stage."
  }
}
run "managed_rest_domain" {
  command = apply
  variables {
    api_gateway_v1  = {}
    custom_domain   = { managed = { domain_name = "api.example.com" } }
    acm_certificate = { existing_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/existing" }
  }
  assert {
    condition     = aws_api_gateway_domain_name.this[0].regional_certificate_arn == var.acm_certificate.existing_arn && aws_api_gateway_base_path_mapping.this[0].stage_name == "default" && aws_api_gateway_base_path_mapping.this[0].api_id == output.api_id
    error_message = "REST domains must map the deployed REST stage."
  }
}
run "existing_http_domain" {
  command = apply
  variables { custom_domain = { existing_name = "api.example.com" } }
  assert {
    condition     = length(aws_apigatewayv2_domain_name.this) == 0 && aws_apigatewayv2_api_mapping.this[0].domain_name == "api.example.com"
    error_message = "Existing domains must only create a mapping."
  }
}
run "existing_rest_domain" {
  command = apply
  variables {
    api_gateway_v1 = {}
    custom_domain  = { existing_name = "api.example.com", base_path = "rest" }
  }
  assert {
    condition     = length(aws_api_gateway_domain_name.this) == 0 && aws_api_gateway_base_path_mapping.this[0].domain_name == "api.example.com" && aws_api_gateway_base_path_mapping.this[0].base_path == "rest"
    error_message = "Existing REST domains must only create a mapping."
  }
}
run "reject_missing_certificate" {
  command = plan
  variables { custom_domain = { managed = { domain_name = "api.example.com" } } }
  expect_failures = [var.custom_domain]
}
run "reject_empty" {
  command = plan
  variables { custom_domain = {} }
  expect_failures = [var.custom_domain]
}
run "reject_mixed_modes" {
  command = plan
  variables { custom_domain = { existing_name = "api.example.com", managed = { domain_name = "api.example.com" } } }
  expect_failures = [var.custom_domain]
}
run "reject_no_stage" {
  command = plan
  variables {
    handlers      = {}
    custom_domain = { existing_name = "api.example.com" }
  }
  expect_failures = [var.custom_domain]
}
run "reject_private" {
  command = plan
  variables {
    api_gateway_v1 = { endpoint_type = "PRIVATE", vpc_endpoint_ids = ["vpce-example"], resource_policy = "{\"Statement\":[]}" }
    custom_domain  = { existing_name = "api.example.com" }
  }
  expect_failures = [var.custom_domain]
}
run "reject_invalid_path" {
  command = plan
  variables { custom_domain = { existing_name = "api.example.com", base_path = "/bad/" } }
  expect_failures = [var.custom_domain]
}

run "managed_edge_domain" {
  command = apply
  variables {
    api_gateway_v1  = { endpoint_type = "EDGE" }
    custom_domain   = { managed = { domain_name = "api.example.com" } }
    acm_certificate = { existing_arn = "arn:aws:acm:us-east-1:123456789012:certificate/existing" }
  }
  assert {
    condition     = aws_api_gateway_domain_name.this[0].certificate_arn == var.acm_certificate.existing_arn && aws_api_gateway_domain_name.this[0].regional_certificate_arn == null && output.custom_domain.target_domain_name == aws_api_gateway_domain_name.this[0].cloudfront_domain_name && output.custom_domain.hosted_zone_id == aws_api_gateway_domain_name.this[0].cloudfront_zone_id
    error_message = "EDGE must use the us-east-1 certificate and expose CloudFront alias details."
  }
}
run "reject_wrong_edge_certificate_region" {
  command = plan
  variables {
    api_gateway_v1  = { endpoint_type = "EDGE" }
    custom_domain   = { managed = { domain_name = "api.example.com" } }
    acm_certificate = { existing_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/existing" }
  }
  expect_failures = [aws_api_gateway_domain_name.this]
}
run "reject_wrong_http_certificate_region" {
  command = plan
  variables {
    custom_domain   = { managed = { domain_name = "api.example.com" } }
    acm_certificate = { existing_arn = "arn:aws:acm:us-east-1:123456789012:certificate/existing" }
  }
  expect_failures = [aws_apigatewayv2_domain_name.this]
}
run "managed_certificate_is_validated_before_domain" {
  command = apply
  variables {
    custom_domain   = { managed = { domain_name = "api.example.com" } }
    acm_certificate = { managed = { domain_name = "api.example.com", hosted_zone_id = "ZTEST" } }
  }
  override_resource {
    target = aws_acm_certificate.this[0]
    values = {
      arn                       = "arn:aws:acm:eu-west-2:123456789012:certificate/managed"
      domain_validation_options = [{ domain_name = "api.example.com", resource_record_name = "_test.api.example.com", resource_record_type = "CNAME", resource_record_value = "_test.acm-validations.aws" }]
    }
  }
  assert {
    condition     = aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].certificate_arn == aws_acm_certificate_validation.this[0].certificate_arn && output.acm_certificate_arn == "arn:aws:acm:eu-west-2:123456789012:certificate/managed"
    error_message = "The domain must consume the issued certificate ARN."
  }
}
run "reject_existing_edge_for_http" {
  command = plan
  variables { custom_domain = { existing_name = "api.example.com" } }
  override_data {
    target = data.aws_api_gateway_domain_name.existing[0]
    values = { endpoint_configuration = [{ types = ["EDGE"], ip_address_type = "ipv4" }], security_policy = "TLS_1_2" }
  }
  expect_failures = [data.aws_api_gateway_domain_name.existing]
}
run "reject_existing_old_tls_for_http" {
  command = plan
  variables { custom_domain = { existing_name = "api.example.com" } }
  override_data {
    target = data.aws_api_gateway_domain_name.existing[0]
    values = { endpoint_configuration = [{ types = ["REGIONAL"], ip_address_type = "ipv4" }], security_policy = "TLS_1_0" }
  }
  expect_failures = [data.aws_api_gateway_domain_name.existing]
}
run "reject_blank_name" {
  command = plan
  variables { custom_domain = { existing_name = " " } }
  expect_failures = [var.custom_domain]
}

run "accepts_existing_name_known_only_at_apply" {
  command = plan
  module { source = "./tests/fixtures/custom_domain_unknown_name" }
}
