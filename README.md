# Terrable API

**A Terraform-first way to define, package, test, and deploy serverless APIs on AWS.**

Terrable API aims to provide the compact developer experience of a serverless application manifest while keeping infrastructure declarative, inspectable, and owned by Terraform. A module instance represents one API and, as the project grows, will connect concise handler definitions to API Gateway, Lambda, IAM, logging, and deployment artifacts.

> [!IMPORTANT]
> Terrable API is experimental and not yet ready for production use. The current implementation creates an API Gateway v2 HTTP API only; it does not yet create routes, stages, integrations, or Lambda functions.

## Why Terrable API?

Serverless APIs often make teams choose between concise application configuration and explicit infrastructure. Terrable API is intended to provide both:

- A small, handler-oriented Terraform interface.
- Normal Terraform plans, state, dependencies, and outputs.
- Reproducible Lambda packaging without a separate deployment CLI.
- Fast local integration testing against [Floci](https://floci.io/).
- Production verification against AWS where emulator parity ends.
- Focused red-green-refactor development, with documentation produced alongside each feature.

The intended interface is deliberately compact:

```hcl
module "example_api" {
  source  = "terrable-dev/terrable-api/aws"
  version = "~> 0.1"

  api_name = "example-api"

  handlers = {
    ExampleHandler = {
      source = "./ExampleHandler.ts"

      http = {
        GET = "/example-path"
      }
    }
  }
}
```

This is the target API, not the current released feature set. Registry publication, handler packaging, and HTTP routes are still on the roadmap.

## What works today

The current module creates one API Gateway v2 HTTP API:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name = "example-api"
}
```

Inputs:

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `api_name` | `string` | Yes | Name of the API Gateway HTTP API. |

Outputs:

| Name | Description |
| --- | --- |
| `api_id` | API Gateway API ID. |
| `api_endpoint` | Default API endpoint. |
| `execution_arn` | API Gateway execution ARN. |

Because there is no stage or route yet, the resulting API is not callable. The current slice exists to establish the public module contract and prove the local testing methodology before adding deployment complexity.

## Local development

### Requirements

- GNU Make.
- Docker or Podman with a running container engine.

Terraform, the AWS provider, Floci, and the AWS CLI are run from pinned container images. A host Terraform or AWS installation is not required.

### Run the tests

```shell
# Fast Terraform contract tests with a mocked AWS provider
make test

# Deploy to Floci, inspect the API independently, and tear it down
make test-floci

# Run both suites
make test-all
```

Set the container engine explicitly when both are installed:

```shell
TERRABLE_CONTAINER_ENGINE=podman make test-all
```

The Floci integration test is intentionally disposable. Each run:

1. Starts a fresh, in-memory Floci container on an isolated network.
2. Applies the module through an ordinary consumer fixture.
3. Calls API Gateway `GetApi` from a separate pinned AWS CLI container.
4. Verifies the deployed API ID, name, protocol, and endpoint.
5. Requires a no-drift Terraform plan.
6. Destroys the API and removes its state, containers, and network.

Future route-bearing tests will also invoke the deployed endpoint over HTTP. Floci verifies the local integration contract; it is not treated as proof of complete AWS parity.

## Development approach

Every feature is delivered as one narrow observable behaviour:

1. **Red:** add a focused test and confirm it fails for the missing behaviour.
2. **Green:** add the smallest implementation that makes it pass.
3. **Refactor:** improve the implementation while keeping the suite green.

Pull requests record the red and green evidence, update user-facing documentation, and add Floci verification whenever infrastructure behavior changes. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full working agreement.

## Roadmap

The project is progressing through independently testable vertical slices:

- [x] API Gateway v2 HTTP API creation and outputs.
- [x] Disposable Floci deployment with independent AWS CLI verification.
- [ ] A callable route backed by a prebuilt Lambda artifact.
- [ ] TypeScript packaging and deterministic deployment artifacts.
- [ ] Per-handler IAM, logs, environment, timeout, and memory configuration.
- [ ] Per-route JWT, Lambda, Cognito, and IAM authorization.
- [ ] REST APIs, endpoint variants, custom domains, and Route53 aliases.
- [ ] Real-AWS release integration tests and Terraform Registry publication.

Notable changes are tracked in [CHANGELOG.md](CHANGELOG.md).

## Contributing

Contributions and design discussion are welcome while the public interface is taking shape. Before opening a change:

1. Read [CONTRIBUTING.md](CONTRIBUTING.md).
2. Keep the change to one observable behaviour.
3. Run `make test-all`.
4. Include the failing and passing test evidence in the pull request.

## License

An open-source license has not yet been selected. A license will be added before the first public release; until then, the repository is available for evaluation and collaboration but should not be treated as a licensed release.
