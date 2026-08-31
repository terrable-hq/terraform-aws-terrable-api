mock_provider "aws" {
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:http-api"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/handler"
    }
  }
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
    }
  }
  mock_resource "aws_resourcegroups_group" {
    defaults = {
      arn = "arn:aws:resource-groups:us-east-1:123456789012:group/terrable-terrable-grouping-test"
    }
  }
}

mock_provider "packager" {}

variables {
  api_name = "terrable-grouping-test"
  tags = {
    Environment = "test"
    Owner       = "platform"
  }
  handlers = {
    Echo = {
      source = "./src/Echo.ts"
      http   = { GET = "/" }
    }
  }
}

run "groups_every_taggable_v2_resource" {
  command = plan

  assert {
    condition = alltrue([for tags in [
      aws_apigatewayv2_api.this[0].tags,
      aws_apigatewayv2_stage.this[0].tags,
      aws_iam_role.handlers["Echo"].tags,
      aws_cloudwatch_log_group.handlers["Echo"].tags,
      aws_lambda_function.handlers["Echo"].tags,
      ] : (
      tags["Environment"] == "test" &&
      tags["Owner"] == "platform" &&
      tags["terrable:deployment"] == "terrable-grouping-test" &&
      length(tags) == 3
    )])
    error_message = "Every taggable V2 deployment resource must receive the shared deployment tags."
  }

  assert {
    condition = (
      local.deployment_tags["Environment"] == "test" &&
      local.deployment_tags["Owner"] == "platform" &&
      local.deployment_tags["terrable:deployment"] == "terrable-grouping-test" &&
      length(local.deployment_tags) == 3
    )
    error_message = "Caller tags must be merged with Terrable's stable deployment tag."
  }
}

run "groups_every_taggable_v1_resource" {
  command = plan

  variables {
    api_gateway_v1 = {}
  }

  assert {
    condition = alltrue([for tags in [
      aws_api_gateway_rest_api.this[0].tags,
      aws_api_gateway_stage.this[0].tags,
      aws_iam_role.handlers["Echo"].tags,
      aws_cloudwatch_log_group.handlers["Echo"].tags,
      aws_lambda_function.handlers["Echo"].tags,
      ] : (
      tags["Environment"] == "test" &&
      tags["Owner"] == "platform" &&
      tags["terrable:deployment"] == "terrable-grouping-test" &&
      length(tags) == 3
    )])
    error_message = "Every taggable V1 deployment resource must receive the shared deployment tags."
  }
}

run "creates_a_tag_query_resource_group" {
  command = plan

  assert {
    condition = (
      aws_resourcegroups_group.this[0].name == "terrable-terrable-grouping-test" &&
      aws_resourcegroups_group.this[0].description == "Resources managed by the terrable-grouping-test Terrable deployment." &&
      jsondecode(aws_resourcegroups_group.this[0].resource_query[0].query).ResourceTypeFilters == ["AWS::AllSupported"] &&
      jsondecode(aws_resourcegroups_group.this[0].resource_query[0].query).TagFilters == [{
        Key    = "terrable:deployment"
        Values = ["terrable-grouping-test"]
      }] &&
      aws_resourcegroups_group.this[0].tags == var.tags
    )
    error_message = "The AWS Resource Group must select every supported resource carrying the deployment tag."
  }
}

run "exposes_the_resource_group_identity" {
  command = apply

  variables {
    handlers = {}
  }

  assert {
    condition = (
      output.resource_group_name == "terrable-terrable-grouping-test" &&
      output.resource_group_arn == "arn:aws:resource-groups:us-east-1:123456789012:group/terrable-terrable-grouping-test"
    )
    error_message = "Consumers must be able to locate the deployment's AWS Resource Group."
  }
}

run "supports_environments_without_deployment_grouping" {
  command = plan

  variables {
    deployment_grouping_enabled = false
  }

  assert {
    condition = (
      length(aws_resourcegroups_group.this) == 0 &&
      aws_apigatewayv2_api.this[0].tags == var.tags &&
      aws_apigatewayv2_stage.this[0].tags == var.tags &&
      aws_lambda_function.handlers["Echo"].tags == var.tags &&
      !contains(keys(aws_apigatewayv2_api.this[0].tags), "terrable:deployment")
    )
    error_message = "Disabling deployment grouping must omit the Resource Group and reserved tag without discarding caller tags."
  }
}

run "reserves_the_deployment_tag" {
  command = plan

  variables {
    tags = {
      "terrable:deployment" = "caller-override"
    }
  }

  expect_failures = [var.tags]
}
