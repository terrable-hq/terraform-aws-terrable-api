mock_provider "aws" {}
variables {
  region   = "us-east-1"
  api_name = "terrable-paths-contract"
}
run "plans_disposable_http_routing_fixture" {
  command = plan
  assert {
    condition = toset(keys(module.subject.handlers)) == toset([
      "TestHandler", "Threads", "Thread", "Message", "Latest", "Files", "Any", "Explicit"
    ])
    error_message = "The AWS fixture must deploy every root, collection, static, named, nested, greedy, ANY and explicit-method routing handler."
  }
}
