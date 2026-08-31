mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/handler"
      id  = "handler-role"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/handler"
    }
  }
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
    }
  }
  mock_resource "aws_api_gateway_stage" {
    defaults = {
      invoke_url = "https://rest-api.execute-api.us-east-1.amazonaws.com/default"
    }
  }
}

mock_provider "packager" {}

override_resource {
  target = aws_iam_role.handlers["One"]
  values = {
    arn = "arn:aws:iam::123456789012:role/one"
    id  = "one-role"
  }
}

override_resource {
  target = aws_iam_role.handlers["Two"]
  values = {
    arn = "arn:aws:iam::123456789012:role/two"
    id  = "two-role"
  }
}

override_resource {
  target = aws_iam_role.handlers["Combined"]
  values = {
    arn = "arn:aws:iam::123456789012:role/combined"
    id  = "combined-role"
  }
}

variables {
  api_name                    = "terrable-iam-test"
  api_gateway_v1              = {}
  deployment_grouping_enabled = false

  global_policies = {
    GlobalPolicy = "arn:aws:iam::123456789012:policy/global"
  }
  global_inline_policies = {
    GlobalInline = jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:eu-west-2:123456789012:parameter/shared"
      }]
    })
  }

  handlers = {
    One = {
      policies = {
        HandlerOnePolicy = "arn:aws:iam::123456789012:policy/handler-one"
      }
      inline_policies = {
        HandlerOneInline = jsonencode({
          Version = "2012-10-17"
          Statement = [{
            Effect   = "Allow"
            Action   = "ssm:GetParameter"
            Resource = "arn:aws:ssm:eu-west-2:123456789012:parameter/one"
          }]
        })
      }
      source = "./src/One.ts"
      http   = { GET = "/" }
    }
    Two = {
      policies = {
        HandlerTwoPolicy = "arn:aws:iam::123456789012:policy/handler-two"
      }
      inline_policies = {
        HandlerTwoInline = jsonencode({
          Version = "2012-10-17"
          Statement = [{
            Effect   = "Allow"
            Action   = "ssm:GetParameter"
            Resource = "arn:aws:ssm:eu-west-2:123456789012:parameter/two"
          }]
        })
      }
      source = "./src/Two.ts"
      http   = { POST = "/" }
    }
    Combined = {
      policies = {
        DuplicateGlobal = "arn:aws:iam::123456789012:policy/global"
        PolicyOne       = "arn:aws:iam::123456789012:policy/handler-one"
        PolicyTwo       = "arn:aws:iam::123456789012:policy/handler-two"
      }
      inline_policies = {
        CombinedOne = jsonencode({
          Version   = "2012-10-17"
          Statement = [{ Effect = "Allow", Action = "ssm:GetParameter", Resource = "arn:aws:ssm:eu-west-2:123456789012:parameter/one" }]
        })
        CombinedTwo = jsonencode({
          Version   = "2012-10-17"
          Statement = [{ Effect = "Allow", Action = "ssm:GetParameter", Resource = "arn:aws:ssm:eu-west-2:123456789012:parameter/two" }]
        })
      }
      source = "./src/Combined.ts"
      http   = { PUT = "/" }
    }
  }
}

run "attaches_global_and_handler_managed_policies_to_the_intended_roles" {
  command = apply

  assert {
    condition = (
      length(aws_iam_role_policy_attachments_exclusive.application) == 3 &&
      aws_iam_role_policy_attachments_exclusive.application["One"].role_name == "one-role" &&
      aws_iam_role_policy_attachments_exclusive.application["One"].policy_arns == toset([
        "arn:aws:iam::123456789012:policy/global",
        "arn:aws:iam::123456789012:policy/handler-one",
      ]) &&
      aws_iam_role_policy_attachments_exclusive.application["Two"].role_name == "two-role" &&
      aws_iam_role_policy_attachments_exclusive.application["Two"].policy_arns == toset([
        "arn:aws:iam::123456789012:policy/global",
        "arn:aws:iam::123456789012:policy/handler-two",
      ]) &&
      aws_iam_role_policy_attachments_exclusive.application["Combined"].role_name == "combined-role" &&
      aws_iam_role_policy_attachments_exclusive.application["Combined"].policy_arns == toset([
        "arn:aws:iam::123456789012:policy/global",
        "arn:aws:iam::123456789012:policy/handler-one",
        "arn:aws:iam::123456789012:policy/handler-two",
      ])
    )
    error_message = "Global managed policies must reach every handler, local policies only their handler, and duplicate ARNs only once per role."
  }
}

run "adds_global_and_handler_inline_policies_without_replacing_logs" {
  command = apply

  assert {
    condition = (
      length(aws_iam_role_policy.application) == 7 &&
      length(aws_iam_role_policy.logs) == 3 &&
      toset([for policy in values(aws_iam_role_policy.application) : policy.name]) ==
      toset(["GlobalInline", "HandlerOneInline", "HandlerTwoInline", "CombinedOne", "CombinedTwo"])
    )
    error_message = "Global and local inline policies must be additive and preserve Terrable's per-handler logs policy."
  }

  assert {
    condition = alltrue([
      for policy in values(aws_iam_role_policy.application) :
      can(jsondecode(policy.policy)) && contains(["one-role", "two-role", "combined-role"], policy.role)
    ])
    error_message = "Inline policy JSON must be attached to the intended Terrable-managed role."
  }
}

run "reconciles_empty_policy_defaults_without_application_permissions" {
  command = apply

  variables {
    global_policies        = {}
    global_inline_policies = {}
    handlers = {
      One = {
        source = "./src/One.ts"
        http   = { GET = "/" }
      }
    }
  }

  assert {
    condition = (
      length(aws_iam_role_policy_attachments_exclusive.application) == 1 &&
      length(aws_iam_role_policy_attachments_exclusive.application["One"].policy_arns) == 0 &&
      length(aws_iam_role_policy.application) == 0 &&
      length(aws_iam_role_policy.logs) == 1 &&
      aws_iam_role.handlers["One"].force_detach_policies
    )
    error_message = "Omitted application policies must reconcile to an empty managed set and retain only Terrable's logging permission."
  }
}

run "rejects_invalid_global_inline_policy_json" {
  command = plan

  variables {
    global_inline_policies = { Broken = "not-json" }
  }

  expect_failures = [var.global_inline_policies]
}

run "rejects_invalid_handler_inline_policy_json" {
  command = plan

  variables {
    handlers = {
      One = {
        source          = "./src/One.ts"
        http            = { GET = "/" }
        inline_policies = { Broken = "not-json" }
      }
    }
  }

  expect_failures = [var.handlers]
}

run "rejects_global_and_handler_policy_name_collisions" {
  command = plan

  variables {
    handlers = {
      One = {
        source   = "./src/One.ts"
        http     = { GET = "/" }
        policies = { GlobalPolicy = "arn:aws:iam::123456789012:policy/local" }
      }
    }
  }

  expect_failures = [var.handlers]
}

run "rejects_reserved_and_colliding_inline_policy_names" {
  command = plan

  variables {
    handlers = {
      One = {
        source = "./src/One.ts"
        http   = { GET = "/" }
        inline_policies = {
          globalinline = jsonencode({ Version = "2012-10-17", Statement = [] })
          logs         = jsonencode({ Version = "2012-10-17", Statement = [] })
        }
      }
    }
  }

  expect_failures = [var.handlers]
}
