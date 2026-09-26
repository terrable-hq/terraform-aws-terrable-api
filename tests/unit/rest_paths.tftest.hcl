mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id               = "rest-api"
      root_resource_id = "root-resource"
      execution_arn    = "arn:aws:execute-api:us-east-1:123456789012:rest-api"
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
  api_name       = "rest-paths-test"
  api_gateway_v1 = {}
}

run "routes_static_named_nested_and_greedy_rest_paths" {
  command = apply
  variables {
    handlers = {
      Root    = { source = "./Root.ts", http = { GET = "/" } }
      Threads = { source = "./Threads.ts", http = { GET = "/threads", POST = "/threads" } }
      Thread  = { source = "./Thread.ts", http = { GET = "/threads/{id}" } }
      Message = { source = "./Message.ts", http = { DELETE = { path = "/threads/{id}/messages/{message_id}" } } }
      Files   = { source = "./Files.ts", http = { ANY = "/files/{proxy+}" } }
      Latest  = { source = "./Latest.ts", http = { GET = "/threads/latest" } }
    }
  }
  assert {
    condition     = length(aws_api_gateway_method.routes) == 7 && length(aws_api_gateway_integration.routes) == 7
    error_message = "REST routes must create one method/integration per method and path."
  }
  assert {
    condition = aws_api_gateway_method.routes["GET /"].resource_id == "root-resource" && alltrue([
      for key, method in aws_api_gateway_method.routes : method.resource_id != "root-resource" if key != "GET /"
    ])
    error_message = "Only root methods may attach to the root resource."
  }
  assert {
    condition = (aws_api_gateway_method.routes["GET /threads"].resource_id == aws_api_gateway_method.routes["POST /threads"].resource_id &&
    aws_api_gateway_method.routes["GET /threads/{}"].resource_id != aws_api_gateway_method.routes["GET /threads/latest"].resource_id)
    error_message = "Methods share a resource only when they use the same path."
  }
  assert {
    condition = alltrue([
      for key, suffix in { "GET /" = "GET/", "GET /threads" = "GET/threads", "GET /threads/{}" = "GET/threads/*", "DELETE /threads/{}/messages/{}" = "DELETE/threads/*/messages/*", "ANY /files/{}" = "*/files/*" } :
      aws_lambda_permission.routes[key].source_arn == "arn:aws:execute-api:us-east-1:123456789012:rest-api/default/${suffix}"
    ])
    error_message = "REST permissions must preserve API, stage, method and literal path segments."
  }
  assert {
    condition = (aws_lambda_permission.routes["GET /"].statement_id == "ApiGateway-GET" &&
      aws_api_gateway_integration.routes["GET /threads/{}"].uri == aws_lambda_function.handlers["Thread"].invoke_arn &&
    aws_api_gateway_integration.routes["GET /threads/{}"].resource_id == aws_api_gateway_method.routes["GET /threads/{}"].resource_id)
    error_message = "Root permission identities must be preserved and each nested method must invoke its declared handler."
  }
  assert {
    condition = (
      toset(keys(local.api_gateway_v1_resource_ids)) == toset(["/", "/threads", "/threads/{}", "/threads/{}/messages", "/threads/{}/messages/{}", "/threads/latest", "/files", "/files/{}"])
      && aws_api_gateway_resource.path_level_1["/threads"].parent_id == "root-resource"
      && aws_api_gateway_resource.path_level_2["/threads/{}"].parent_id == aws_api_gateway_resource.path_level_1["/threads"].id
      && aws_api_gateway_resource.path_level_4["/threads/{}/messages/{}"].parent_id == aws_api_gateway_resource.path_level_3["/threads/{}/messages"].id
      && aws_api_gateway_resource.path_level_4["/threads/{}/messages/{}"].path_part == "{message_id}"
      && aws_api_gateway_resource.path_level_2["/files/{}"].path_part == "{proxy+}"
    )
    error_message = "REST resources must deduplicate ancestors and attach every literal or parameter segment to its immediate parent."
  }

}

run "same_parameter_name_shares_a_resource_across_methods" {
  command = apply
  variables {
    handlers = {
      Read  = { source = "./Read.ts", http = { GET = "/threads/{id}" } }
      Write = { source = "./Write.ts", http = { POST = "/threads/{id}" } }
    }
  }
  assert {
    condition     = aws_api_gateway_method.routes["GET /threads/{}"].resource_id == aws_api_gateway_method.routes["POST /threads/{}"].resource_id
    error_message = "Different methods for one parameterized path share the REST resource."
  }
}

run "keeps_permission_statements_unique_within_one_handler" {
  command = apply
  variables {
    handlers = { Shared = { source = "./Handler.ts", http = { GET = "/threads", get = "/messages" } } }
  }
  assert {
    condition     = length(distinct([for permission in aws_lambda_permission.routes : permission.statement_id])) == 2
    error_message = "Same-method routes within one function need distinct permission IDs."
  }
}

run "parameter_rename_keeps_the_resource_instance_key" {
  command = apply
  variables {
    handlers = { Renamed = { source = "./Handler.ts", http = { GET = "/threads/{new_name}/messages" } } }
  }
  assert {
    condition = (
      aws_api_gateway_resource.path_level_2["/threads/{}"].path_part == "{new_name}"
      && aws_api_gateway_resource.path_level_3["/threads/{}/messages"].parent_id == aws_api_gateway_resource.path_level_2["/threads/{}"].id
    )
    error_message = "Parameter names belong to path_part, not resource instance keys, so a rename updates the existing variable child."
  }
  assert {
    condition = try(
      aws_api_gateway_method.routes["GET /threads/{}/messages"].resource_id == aws_api_gateway_resource.path_level_3["/threads/{}/messages"].id &&
      aws_api_gateway_integration.routes["GET /threads/{}/messages"].resource_id == aws_api_gateway_resource.path_level_3["/threads/{}/messages"].id &&
      local.api_gateway_v1_deployment_routes["GET /threads/{}/messages"].path == "/threads/{new_name}/messages",
    false)
    error_message = "REST parameter renames must retain method/integration keys and still change the deployed path snapshot."
  }
}

run "root_only_preserves_existing_resource_ownership" {
  command = apply
  variables {
    handlers = { Root = { source = "./Root.ts", http = { GET = "/" } } }
    cors     = { allow_origins = ["*"] }
  }
  assert {
    condition = (
      length(local.api_gateway_v1_resource_ids) == 1
      && aws_api_gateway_method.routes["GET /"].resource_id == "root-resource"
      && aws_api_gateway_method.cors_preflight[0].resource_id == "root-resource"
      && length(aws_api_gateway_method.nested_cors_preflight) == 0
    )
    error_message = "Root-only consumers must retain their original method and CORS addresses without child resources."
  }
}

run "v2_does_not_create_rest_resource_tree" {
  command = apply
  variables {
    api_gateway_v1 = null
    handlers       = { Thread = { source = "./Thread.ts", http = { GET = "/threads/{id}" } } }
  }
  assert {
    condition     = length(local.api_gateway_v1_resource_ids) == 0 && length(aws_api_gateway_resource.path_level_1) == 0 && length(aws_api_gateway_method.routes) == 0
    error_message = "V2 must remain independent of REST path resources."
  }
}

run "accepts_sixteen_segments" {
  command = apply
  variables {
    handlers = { Deep = { source = "./Deep.ts", http = { GET = "/p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16" } } }
  }
  assert {
    condition     = length(local.api_gateway_v1_resource_ids) == 17 && aws_api_gateway_resource.path_level_16["/p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16"].path_part == "p16"
    error_message = "The documented sixteen-segment REST path boundary must create every ancestor."
  }
}

run "rejects_seventeen_rest_segments" {
  command = plan
  variables {
    handlers = { Deep = { source = "./Deep.ts", http = { GET = "/p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16/p17" } } }
  }
  expect_failures = [var.handlers]
}

run "v2_is_not_subject_to_rest_depth_bound" {
  command = plan
  variables {
    api_gateway_v1 = null
    handlers       = { Deep = { source = "./Deep.ts", http = { GET = "/p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16/p17" } } }
  }
  assert {
    condition     = aws_apigatewayv2_route.routes["GET /p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16/p17"].route_key == "GET /p1/p2/p3/p4/p5/p6/p7/p8/p9/p10/p11/p12/p13/p14/p15/p16/p17"
    error_message = "REST dependency depth must not impose an artificial limit on V2."
  }
}

run "rejects_conflicting_parameter_names" {
  command = plan
  variables {
    handlers = {
      One = { source = "./One.ts", http = { GET = "/threads/{id}" } }
      Two = { source = "./Two.ts", http = { POST = "/threads/{thread_id}/messages" } }
    }
  }
  expect_failures = [var.handlers]
}

run "rejects_normal_and_greedy_siblings" {
  command = plan
  variables {
    handlers = {
      One = { source = "./One.ts", http = { GET = "/files/{id}" } }
      Two = { source = "./Two.ts", http = { POST = "/files/{proxy+}" } }
    }
  }
  expect_failures = [var.handlers]
}

run "rejects_rest_literal_tilde" {
  command = plan
  variables {
    handlers = { Invalid = { source = "./Handler.ts", http = { GET = "/~user" } } }
  }
  expect_failures = [var.handlers]
}
