mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/handler"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/handler"
    }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "http-api"
      api_endpoint  = "https://http-api.execute-api.us-east-1.amazonaws.com"
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:http-api"
    }
  }
}

mock_provider "packager" {
  mock_data "packager_bundle" {
    defaults = {
      artifact_path = "/build/handler.zip"
      base64sha256  = "artifact-hash"
    }
  }
}

variables {
  api_name = "routing-test"
}

run "routes_static_named_nested_and_greedy_paths" {
  command = apply
  variables {
    handlers = {
      Root    = { source = "./Root.ts", http = { GET = "/" } }
      Threads = { source = "./Threads.ts", http = { get = "/threads" } }
      Thread  = { source = "./Thread.ts", http = { GET = "/threads/{id}" } }
      Message = { source = "./Message.ts", http = { DELETE = { path = "/threads/{id}/messages/{message_id}" } } }
      Files   = { source = "./Files.ts", http = { ANY = "/files/{proxy+}" } }
      Latest  = { source = "./Latest.ts", http = { GET = "/threads/latest" } }
      Case    = { source = "./Case.ts", http = { GET = "/Threads" } }
    }
  }
  assert {
    condition = toset(keys(aws_apigatewayv2_route.routes)) == toset([
      "GET /", "GET /threads", "GET /threads/{id}",
      "DELETE /threads/{id}/messages/{message_id}", "ANY /files/{proxy+}",
      "GET /threads/latest", "GET /Threads"
    ])
    error_message = "Routes must preserve paths and normalize methods, including repeated methods at distinct paths."
  }
  assert {
    condition = alltrue([
      for key, name in { "GET /threads" = "Threads", "GET /threads/{id}" = "Thread", "DELETE /threads/{id}/messages/{message_id}" = "Message", "ANY /files/{proxy+}" = "Files" } :
      aws_apigatewayv2_route.routes[key].target == "integrations/${aws_apigatewayv2_integration.handlers[name].id}"
    ])
    error_message = "Each full route must target its declared handler."
  }
  assert {
    condition = alltrue([
      for key, suffix in { "GET /" = "GET/", "GET /threads" = "GET/threads", "GET /threads/{id}" = "GET/threads/*", "DELETE /threads/{id}/messages/{message_id}" = "DELETE/threads/*/messages/*", "ANY /files/{proxy+}" = "*/files/*" } :
      aws_lambda_permission.v2_routes[key].source_arn == "arn:aws:execute-api:us-east-1:123456789012:http-api/$default/${suffix}"
    ])
    error_message = "Invoke permissions must retain API, stage, method and literal path segments, wildcarding parameters only."
  }
  assert {
    condition     = aws_lambda_permission.v2_routes["GET /"].statement_id == "ApiGatewayV2-GET"
    error_message = "Existing root permission identities must remain stable."
  }
}

run "keeps_permission_ids_unique_for_same_handler_method" {
  command = apply
  variables {
    handlers = {
      Shared = { source = "./Shared.ts", http = { GET = "/threads", get = "/messages", POST = "/threads" } }
    }
  }
  assert {
    condition     = length(distinct([for permission in aws_lambda_permission.v2_routes : permission.statement_id])) == 3
    error_message = "Distinct routes attached to one function need unique permission statement IDs even after method normalization."
  }
}

run "accepts_literal_unreserved_characters_and_root_greedy" {
  command = plan
  variables {
    handlers = {
      Static   = { source = "./Handler.ts", http = { GET = "/v1.0/my-files_~" } }
      CatchAll = { source = "./Handler.ts", http = { ANY = "/{proxy+}" } }
    }
  }
  assert {
    condition     = aws_apigatewayv2_route.routes["GET /v1.0/my-files_~"].route_key == "GET /v1.0/my-files_~"
    error_message = "Literal unreserved URL characters must remain unchanged."
  }
}

run "rejects_missing_leading_slash" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "threads" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_trailing_slash" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_empty_path" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_repeated_slash" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads//messages" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_dot_segment" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/./messages" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_parent_segment" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/../messages" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_space" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/thread name" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_newline" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads\n" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_query" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads?sort=new" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_fragment" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads#new" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_literal_wildcard" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/*" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_percent_encoded_template" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/%7Bid%7D" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_partial_parameter" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/prefix-{id}" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_missing_brace" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/{id" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_empty_parameter" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/{}" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_parameter_punctuation" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/{item.id}" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_duplicate_parameter" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/threads/{id}/messages/{id}" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_nonterminal_greedy" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/files/{proxy+}/tail" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_double_greedy" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/{one+}/{two+}" } } }
  }
  expect_failures = [var.handlers]
}

run "rejects_duplicate_normalized_route" {
  command = plan
  variables {
    handlers = {
      One = { source = "./One.ts", http = { GET = "/threads" } }
      Two = { source = "./Two.ts", http = { get = "/threads" } }
    }
  }
  expect_failures = [var.handlers]
}

run "rejects_renamed_parameter_ambiguity" {
  command = plan
  variables {
    handlers = {
      One = { source = "./One.ts", http = { GET = "/threads/{id}" } }
      Two = { source = "./Two.ts", http = { GET = "/threads/{name}" } }
    }
  }
  expect_failures = [var.handlers]
}

run "accepts_rest_v1_parameterized_paths" {
  command = plan
  variables {
    api_gateway_v1 = {}
    handlers       = { Thread = { source = "./Thread.ts", http = { GET = "/threads/{id}" } } }
  }
  assert {
    condition     = aws_api_gateway_method.routes["GET /threads/{}"].http_method == "GET"
    error_message = "Both API versions must accept parameterized paths."
  }
}
