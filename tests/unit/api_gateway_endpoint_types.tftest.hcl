mock_provider "aws" {}

mock_provider "packager" {}

variables {
  api_name       = "terrable-endpoint-types-test"
  api_gateway_v1 = {}
}

run "defaults_v1_to_regional" {
  command = plan

  assert {
    condition     = one(aws_api_gateway_rest_api.this[0].endpoint_configuration).types == tolist(["REGIONAL"])
    error_message = "V1 REST APIs must remain Regional by default without private endpoint configuration."
  }
}

run "supports_edge_optimized_v1_endpoints" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type = "EDGE"
    }
  }

  assert {
    condition     = one(aws_api_gateway_rest_api.this[0].endpoint_configuration).types == tolist(["EDGE"])
    error_message = "V1 REST APIs must pass the selected edge-optimized endpoint type to AWS."
  }
}

run "supports_private_v1_endpoints" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type    = "PRIVATE"
      vpc_endpoint_ids = ["vpce-0123456789abcdef0"]
      resource_policy = jsonencode({
        Version = "2012-10-17"
        Statement = [{
          Effect    = "Allow"
          Principal = "*"
          Action    = "execute-api:Invoke"
          Resource  = "execute-api:/*"
        }]
      })
    }
  }

  assert {
    condition = (
      one(aws_api_gateway_rest_api.this[0].endpoint_configuration).types == tolist(["PRIVATE"]) &&
      one(aws_api_gateway_rest_api.this[0].endpoint_configuration).vpc_endpoint_ids == toset(["vpce-0123456789abcdef0"]) &&
      one(aws_api_gateway_rest_api.this[0].endpoint_configuration).ip_address_type == "dualstack" &&
      jsondecode(aws_api_gateway_rest_api.this[0].policy).Statement[0].Action == "execute-api:Invoke"
    )
    error_message = "Private V1 REST APIs must carry their VPC endpoint association, dual-stack setting and resource policy."
  }
}

run "rejects_unknown_v1_endpoint_types" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type = "GLOBAL"
    }
  }

  expect_failures = [var.api_gateway_v1]
}

run "rejects_private_v1_without_vpc_endpoints" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type = "PRIVATE"
      resource_policy = jsonencode({
        Version   = "2012-10-17"
        Statement = []
      })
    }
  }

  expect_failures = [var.api_gateway_v1]
}

run "rejects_private_v1_without_a_resource_policy" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type    = "PRIVATE"
      vpc_endpoint_ids = ["vpce-0123456789abcdef0"]
    }
  }

  expect_failures = [var.api_gateway_v1]
}

run "rejects_vpc_endpoints_for_public_v1" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type    = "REGIONAL"
      vpc_endpoint_ids = ["vpce-0123456789abcdef0"]
    }
  }

  expect_failures = [var.api_gateway_v1]
}

run "rejects_invalid_v1_resource_policy_json" {
  command = plan

  variables {
    api_gateway_v1 = {
      endpoint_type    = "PRIVATE"
      vpc_endpoint_ids = ["vpce-0123456789abcdef0"]
      resource_policy  = "not-json"
    }
  }

  expect_failures = [var.api_gateway_v1]
}

run "keeps_v2_http_apis_regional_only" {
  command = plan

  variables {
    api_gateway_v1 = null
  }

  assert {
    condition = (
      length(aws_api_gateway_rest_api.this) == 0 &&
      aws_apigatewayv2_api.this[0].protocol_type == "HTTP"
    )
    error_message = "V2 must remain a Regional HTTP API without the V1 endpoint-type configuration."
  }
}
