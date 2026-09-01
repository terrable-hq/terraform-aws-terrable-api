# Terrable API

**A Terraform-first way to define, package, test, and deploy serverless APIs on AWS.**

Terrable API aims to provide the compact developer experience of a serverless application manifest while keeping infrastructure declarative, inspectable, and owned by Terraform. A module instance represents one API and, as the project grows, will connect concise handler definitions to API Gateway, Lambda, IAM, logging, and deployment artifacts.

> [!IMPORTANT]
> Terrable API is experimental and not yet ready for production use. It creates callable API Gateway V2 HTTP APIs or V1 REST APIs with bundled JavaScript/TypeScript Lambdas. Both support unauthenticated methods on `/` only; nested routes are not implemented.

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
  runtime  = "nodejs20.x"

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

This is the target API, not the current released feature set. Module Registry publication and nested HTTP routes are still on the roadmap.

## What works today

By default, the module creates one API Gateway V2 HTTP API. Without handlers it remains empty:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name = "example-api"

  tags = {
    Environment = "development"
    Team        = "platform"
  }
}
```

Add handlers to make the V2 API callable. Each handler is bundled once, deployed as a Lambda, and connected to its unauthenticated root methods through a shared Lambda proxy integration:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name           = "example-api"
  log_retention_days = 3

  handlers = {
    TestHandler = {
      source = "./src/Echo.ts"
      http = {
        GET  = "/"
        POST = "/"
        PUT  = "/"
      }
    }
  }
}
```

Both API versions accept `ANY`, `DELETE`, `GET`, `HEAD`, `OPTIONS`, `PATCH`, `POST`, and `PUT` (case-insensitive). Only `/` is supported, with one handler per method. `ANY` permissions wildcard the method only; invocation permissions remain scoped to the selected API, stage and root path.

V2 routes are published automatically to the `$default` stage, so `api_endpoint` is callable without a stage suffix. V2 uses [Lambda payload format `2.0`](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-develop-integrations-lambda.html): handlers read the method from `event.requestContext.http.method` and the body from `event.body`.

Set `api_gateway_v1 = {}` in the same module block to use a Regional V1 REST API instead. V1 routes are published to the named `default` stage and `api_endpoint` includes `/default`. Packaging, runtime settings, IAM and logs are shared between both versions.

V1 REST APIs support `REGIONAL`, `EDGE`, and `PRIVATE` endpoints. `REGIONAL` remains the default; select an edge-optimized public endpoint explicitly:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "example"
  api_gateway_v1 = {
    endpoint_type = "EDGE"
  }
}
```

A private REST API must associate at least one existing execute-api interface VPC endpoint and carry a valid API Gateway resource policy. Terrable accepts both as caller-owned inputs and forces the AWS-required dual-stack address type; it does not create network resources or invent access policy:

```hcl
module "api" {
  source = "../path/to/terrable"

  api_name = "internal-example"
  api_gateway_v1 = {
    endpoint_type    = "PRIVATE"
    vpc_endpoint_ids = [aws_vpc_endpoint.execute_api.id]
    resource_policy  = data.aws_iam_policy_document.private_api.json
  }
}
```

Public V1 APIs must not set `vpc_endpoint_ids`. V2 HTTP APIs are always Regional in AWS and therefore have no endpoint-type setting. Endpoint-type updates are visible Terraform changes; AWS supports edge-optimized to Regional or private, Regional to edge-optimized or private, and private to Regional, but not private directly to edge-optimized. Review endpoint migrations before applying them.

For example, a V2 `src/Echo.ts` can export:

```typescript
type Event = {
  requestContext: { http: { method: string } };
  body: string | null;
};

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      method: event.requestContext.http.method,
      body: event.body,
    }),
  };
}
```

V1 handlers receive the method as `event.httpMethod` instead.

### Lambda packaging

The module uses [`terrable-hq/packager` 0.2.0](https://registry.terraform.io/providers/terrable-hq/packager/0.2.0). `terraform init` installs the provider normally. Its embedded esbuild bundles JavaScript/TypeScript imports into a deterministic ZIP containing CommonJS `index.js`; **Node.js, npm and Rolldown are not required for bundling**. Node.js runs in AWS Lambda, not on the machine running Terraform.

- Export a function named `handler`. Lambdas default to `nodejs24.x` and use `index.handler`, 128 MB memory and a 3-second timeout. Set `runtime` to pass another runtime identifier through to AWS for every handler; Terrable does not maintain an allow-list, so new AWS runtime versions do not require a module release.
- Relative handler sources and `build_directory` resolve from the root Terraform configuration. When composing another local module, pass `${path.module}/src/Echo.ts` to locate sources beside that module.
- Artifacts default to `.terrable/build` (gitignored). Set `build_directory` to a writable absolute or root-relative directory when sources are read-only. Preserve artifacts at the same path between a saved plan and its apply.
- Changes to imported source files are rebundled and uploaded through Lambda's `source_code_hash`.
- Install third-party dependencies into `node_modules` before planning. Packager transpiles TypeScript without type-checking and is not a package installer; native addons, extra assets and bundler plugins are not supported by this module.
- Each Lambda has its own Terraform-managed `/aws/lambda/<function-name>` log group and permissions to create execution-environment-specific streams and write events only within that group. Set the module-wide `log_retention_days` input to change every handler log group's retention from the 14-day default.
- Function and role names are `${api_name}-${handler_name}`; keep the combined name within 64 characters using letters, digits, `_` and `-`.

### Deployment grouping

Each module instance creates one regional [AWS Resource Group](https://docs.aws.amazon.com/ARG/latest/userguide/resource-groups.html) for its deployment. Terrable applies `terrable:deployment = api_name` and any caller-supplied `tags` to every resource type that the AWS provider allows to be tagged. The Resource Group queries that tag across all resource types supported by AWS Resource Groups, giving the deployment one saved AWS view of its supported members.

The group is named `terrable-<normalised-api-name>`: the API name is lowercased, unsupported characters become `-`, and the result is limited to AWS's 128-character group-name limit. Use an `api_name` that remains unique after normalisation within an AWS account and Region. `terrable:deployment` is reserved; set ordinary organizational tags through `tags` instead. The Resource Group itself receives those caller tags but is the container rather than a member of its own query.

[AWS Resource Group membership support](https://docs.aws.amazon.com/ARG/latest/userguide/supported-resources.html) is narrower than AWS tagging support. API Gateway V1/V2 APIs, V1 stages, Lambda functions, and CloudWatch log groups currently appear as tag-query members. IAM roles and API Gateway V2 stages receive the shared tags but are not currently supported as members. API Gateway methods, routes, integrations and deployments, Lambda permissions, and inline IAM role policies cannot be tagged through the AWS provider, so remain associated through their tagged parent and Terraform state. The Resource Group is a discovery and operations view; Terraform state remains the lifecycle authority for every resource.

Set `deployment_grouping_enabled = false` only for AWS-compatible environments that cannot implement Resource Groups or persist Terrable's required tag, such as the pinned Floci test emulator. Terrable then omits `terrable:deployment` and the Resource Group, while ordinary caller `tags` remain active; `resource_group_name` and `resource_group_arn` are `null`.

Inputs:

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `api_name` | `string` | Yes | Name of the selected API Gateway API. |
| `api_gateway_v1` | `object({ endpoint_type?, vpc_endpoint_ids?, resource_policy? })` | No | Selects a V1 REST API. Defaults to `REGIONAL`; also supports `EDGE` and `PRIVATE`. Private APIs require endpoint IDs and a JSON resource policy. |
| `handlers` | `map(object)` | No | Handler sources and HTTP method-to-root-path mappings. Bundled and deployed for V1 or V2. |
| `runtime` | `string` | No | AWS Lambda runtime identifier for every handler; defaults to `nodejs24.x`. |
| `build_directory` | `string` | No | Artifact directory; defaults to `.terrable/build`. |
| `log_retention_days` | `number` | No | CloudWatch Logs retention for every handler log group; defaults to `14`. |
| `tags` | `map(string)` | No | Tags added to every taggable deployment resource. `terrable:deployment` is reserved and added automatically. |
| `deployment_grouping_enabled` | `bool` | No | Add Terrable's deployment tag and create the AWS Resource Group; defaults to `true`. Disable only for unsupported emulators. |

Outputs:

| Name | Description |
| --- | --- |
| `api_id` | API Gateway API ID. |
| `api_endpoint` | V1 `default` stage URL, or the V2 API endpoint. `null` for V1 without routes; V2 retains its endpoint but is not callable without routes. |
| `execution_arn` | API Gateway execution ARN. |
| `resource_group_name` | Name of the deployment's AWS Resource Group. |
| `resource_group_arn` | ARN of the deployment's AWS Resource Group. |

Selecting V1 replaces the V2 API rather than upgrading it in place; review the plan before switching an existing deployment. Existing empty V2 APIs keep their identity and outputs. V2 handler declarations that were previously ignored now create Lambda resources and routes; review that plan when upgrading.

## Local development

### Requirements

- GNU Make.
- Docker or Podman with a running container engine.

Terraform, Floci, the AWS CLI and Bruno run in pinned upstream container images; provider versions are recorded in the dependency lock files. A host Terraform, AWS CLI, Bruno, Node.js, Rolldown, Java or Maven installation is not required.

The Floci test mounts the engine's Docker-compatible socket so it can launch real Lambda runtime containers. This gives Floci control of that engine: use a trusted local development engine, not a production daemon. Podman's socket is detected automatically; use `TERRABLE_DOCKER_SOCKET=/path/to/socket` for a nonstandard Docker socket. No host ports or real AWS credentials are used.

### Run the tests

```shell
# Fast Terraform contract tests with mocked providers
make test

# Deploy both API versions, call them, update their code, and tear them down
make test-floci

# Verify signed provider checksums for Linux AMD64 and ARM64 containers
make test-locks

# Run every check
make test-all
```

Run one integration scenario with `./scripts/test-floci.sh http-api`, `./scripts/test-floci.sh rest-api-regional`, or `./scripts/test-floci.sh rest-api-edge`. Set `TERRABLE_CONTAINER_ENGINE=docker` or `podman` when both are installed.

### Continuous integration

The `Test` workflow runs Terraform tests, provider-lock verification and a three-scenario integration matrix: V2 HTTP, V1 Regional, and V1 edge-optimized. Each integration job deploys its API, inspects it through an independent AWS CLI container, runs the same GET/POST/PUT behaviour checks, updates an imported source file, verifies the changed responses, and destroys the deployment. HTTP reports are retained even when a later step fails.

`make test-floci` runs all three scenarios sequentially locally. Provider caching is optional:

```shell
TERRABLE_PROVIDER_CACHE_DIR="$PWD/.terrable/provider-cache" make test-floci
```

Each scenario owns its emulator, network, state, source copy, build artifacts and reports. The harness attempts destroy and container/network cleanup on every failure path. Apply and destroy use `-parallelism=1` for a known Floci REST-method race; module consumers retain Terraform's normal parallelism.

### Provider lock files

The root and both Floci fixture lock files must contain the unpacked-package (`h1:`) checksums for `linux_amd64` (GitHub Actions/Intel) and `linux_arm64` (ARM containers, including Apple Silicon). Signed ZIP (`zh:`) checksums allow installation, but read-only init cannot save the platform's missing `h1:` checksum for subsequent validation. Keep `-lockfile=readonly` enabled in tests.

After changing provider versions, regenerate the platform checksums and synchronise the fixture:

```shell
./scripts/terraform.sh providers lock -platform=linux_amd64 -platform=linux_arm64
cp .terraform.lock.hcl tests/integration/floci/api_gateway/.terraform.lock.hcl
cp .terraform.lock.hcl tests/integration/floci/http_api/.terraform.lock.hcl
make test-locks
```

`scripts/test-provider-locks.sh` checks lockfile equality, then uses Terraform's [signed registry package verification](https://developer.hashicorp.com/terraform/cli/commands/providers/lock) in a disposable container to ensure neither architecture needs additional checksums. It downloads both architectures' packages without executing foreign binaries or modifying the checkout. `make test-all` runs this check before the suites.

### Behaviour integration tests

`Terrable Testing/API Gateway V1` contains the GET/POST/PUT requests and response assertions used for both API versions. The folder keeps its existing name so the collection remains unchanged. The containerized Bruno runner joins the disposable Floci network and receives the deployed endpoint; no URL editing or host installation is needed.

Each scenario verifies the control-plane and observable behaviour:

1. Apply an ordinary consumer configuration.
2. Read the API through a separate AWS CLI container and verify its identity and API/protocol type; the V1 scenarios require their selected `REGIONAL` or `EDGE` configuration.
3. Call GET, POST and PUT and require their expected status and complete response body.
4. Change an imported TypeScript file and apply again.
5. Call the same endpoints and require the updated response.
6. Destroy the deployment and clean up its disposable environment.

This proves that Terraform creates both public V1 endpoint types and the V2 API as callable APIs, routes each method to Lambda, packages imported code, deploys changes, and returns Lambda responses. It deliberately does not assert emulator resource IDs, Lambda ZIP hashes or refreshed-plan internals. Terraform contract tests separately cover private V1 configuration, validation, permissions and integration configuration.

V2 uses API Gateway payload format `2.0`; its fixture reads `event.requestContext.http.method`. V1 retains the payload 1.0 `event.httpMethod` contract. Floci exercises these same event shapes, so the HTTP tests no longer contain a payload-format fallback.

The fixture intentionally uses a relative local module source to test this checkout. Floci is useful behavioural evidence, but it does not prove AWS IAM enforcement, edge-optimized routing, private VPC reachability or complete service parity. Private endpoint invocation and public endpoint migration/no-drift checks require a native-AWS environment; a future suite can run those lifecycles against `api_endpoint`, require a normal empty Terraform plan, and use CloudWatch Logs only for explicitly tested logging behaviour or failure diagnostics.

JUnit reports are retained under `.terrable/test-results/floci/<scenario>/{bundled,updated}/results.xml`. The disposable test does not publish host ports or leave the API running.

**Runtime validation (31/08/2026):** both complete stock-Floci HTTP and REST lifecycles pass locally on Colima/Docker, including updated responses and destroy. A prior macOS/Podman source-update run failed when Floci restarted its Lambda runtime container; Docker is the verified local path. This local result does not establish a Linux CI result.

With Colima already running, select Docker explicitly:

```shell
DOCKER_CONTEXT=colima TERRABLE_CONTAINER_ENGINE=docker make test-all
```

## Development approach

Every feature is delivered as one narrow observable behaviour:

1. **Red:** add a focused test and confirm it fails for the missing behaviour.
2. **Green:** add the smallest implementation that makes it pass.
3. **Refactor:** improve the implementation while keeping the suite green.

Pull requests record the red and green evidence, update user-facing documentation, and add Floci verification whenever infrastructure behavior changes. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full working agreement.

## Roadmap

The project is progressing through independently testable vertical slices:

- [x] API Gateway v2 HTTP API creation and outputs.
- [x] Disposable Floci deployment with endpoint behaviour verification.
- [x] API Gateway V1 REST API creation with root methods.
- [x] Callable V1 root routes backed by Lambda proxy integrations and a deployment stage.
- [x] Equivalent V2 HTTP API root routes, shared Lambda packaging/IAM/logs, and automatic stage deployment.
- [x] Self-contained TypeScript packaging and deterministic deployment artifacts.
- [ ] Per-handler IAM, logs, environment, timeout, and memory configuration.
- [ ] Per-route JWT, Lambda, Cognito, and IAM authorization.
- [ ] Nested REST resources, endpoint variants, custom domains, and Route53 aliases.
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
