mock_provider "aws" {}
variables {
  region   = "us-east-1"
  api_name = "terrable-rest-paths-contract"
}
run "plans_initial_rest_routing_fixture" {
  command = plan
  assert {
    condition = toset(keys(module.subject.handlers)) == toset([
      "Root", "Threads", "Thread", "Message", "Latest", "Files", "Any", "Explicit", "Mutable", "Rename"
    ])
    error_message = "The AWS fixture must deploy root, static, parameterized, greedy, ANY, mutable and renamed-parent/child routes."
  }
}
run "plans_updated_rest_routing_fixture" {
  command = plan
  variables { updated = true }
  assert {
    condition     = length(module.subject.handlers) == 10
    error_message = "Routing edits must retain all handler functions while replacing obsolete paths and renaming parameters."
  }
}
