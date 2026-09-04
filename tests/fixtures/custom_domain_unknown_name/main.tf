resource "terraform_data" "domain" {
  input = "api.example.com"
}

module "api" {
  source        = "../../.."
  api_name      = "computed-domain-name"
  custom_domain = { existing_name = terraform_data.domain.output }
  handlers      = { hello = { source = "hello.js", http = { GET = "/" } } }
}
