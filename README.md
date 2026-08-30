# Terrable API

**A Terraform-first way to define, package, test, and deploy serverless APIs on AWS.**

Terrable API aims to provide the compact developer experience of a serverless application manifest while keeping infrastructure declarative, inspectable, and owned by Terraform. A module instance represents one API and, as the project grows, will connect concise handler definitions to API Gateway, Lambda, IAM, logging, and deployment artifacts.

> [!IMPORTANT]
> Terrable API is experimental and not yet ready for production use. It creates either an empty API Gateway v2 HTTP API or a callable V1 REST API with bundled JavaScript/TypeScript Lambdas. V1 supports unauthenticated methods on `/` only; nested routes and V2 handlers are not implemented.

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

This is the target API, not the current released feature set. Module Registry publication and nested HTTP routes are still on the roadmap.

## What works today

By default, the module creates one API Gateway v2 HTTP API:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name = "example-api"
}
```

Set `api_gateway_v1` to create a regional V1 REST API instead. Each handler is bundled once, deployed as a Lambda, and connected to its unauthenticated root methods through Lambda proxy integrations:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name       = "example-api"
  api_gateway_v1 = {}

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

The V1 slice accepts `ANY`, `DELETE`, `GET`, `HEAD`, `OPTIONS`, `PATCH`, `POST`, and `PUT` (case-insensitive). Only `/` is supported, with one handler per method. Routes are published to the `default` stage; `api_endpoint` is its callable base URL.

For example, `src/Echo.ts` can export:

```typescript
export async function handler(event: { httpMethod: string; body: string | null }) {
  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ method: event.httpMethod, body: event.body }),
  };
}
```

### Lambda packaging

The module uses [`terrable-hq/packager` 0.2.0](https://registry.terraform.io/providers/terrable-hq/packager/0.2.0). `terraform init` installs the provider normally. Its embedded esbuild bundles JavaScript/TypeScript imports into a deterministic ZIP containing CommonJS `index.js`; **Node.js, npm and Rolldown are not required for bundling**. Node.js runs in AWS Lambda, not on the machine running Terraform.

- Export a function named `handler`. Lambdas use `nodejs22.x`, `index.handler`, 128 MB memory and a 3-second timeout.
- Relative handler sources and `build_directory` resolve from the root Terraform configuration. When composing another local module, pass `${path.module}/src/Echo.ts` to locate sources beside that module.
- Artifacts default to `.terrable/build` (gitignored). Set `build_directory` to a writable absolute or root-relative directory when sources are read-only. Preserve artifacts at the same path between a saved plan and its apply.
- Changes to imported source files are rebundled and uploaded through Lambda's `source_code_hash`.
- Install third-party dependencies into `node_modules` before planning. Packager transpiles TypeScript without type-checking and is not a package installer; native addons, extra assets and bundler plugins are not supported by this module.
- Each Lambda has its own execution role, log group (14-day retention), and permissions to write only its own logs. Application IAM, environment variables and runtime tuning are not exposed yet.
- Function and role names are `${api_name}-${handler_name}`; keep the combined name within 64 characters using letters, digits, `_` and `-`.

Inputs:

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `api_name` | `string` | Yes | Name of the selected API Gateway API. |
| `api_gateway_v1` | `object({})` | No | Selects an API Gateway V1 REST API when set. |
| `handlers` | `map(object)` | No | Handler sources and HTTP method-to-path mappings. Bundled and deployed for V1 only. |
| `build_directory` | `string` | No | Artifact directory; defaults to `.terrable/build`. |

Outputs:

| Name | Description |
| --- | --- |
| `api_id` | API Gateway API ID. |
| `api_endpoint` | V1 `default` stage URL, or the V2 API endpoint. `null` for V1 without routes. |
| `execution_arn` | API Gateway execution ARN. |

The V2 API still has no routes. Selecting V1 replaces the V2 API rather than upgrading it in place; review the plan before switching an existing deployment.

## Local development

### Requirements

- GNU Make.
- Docker or Podman with a running container engine.

Terraform, the AWS CLI and Bruno run in pinned container images; provider versions are recorded in the dependency lock files. Floci is built locally from pinned source and images with a small test-only compatibility patch. The first build downloads Maven dependencies; later runs reuse cached layers. A host Terraform, AWS CLI, Bruno, Node.js, Rolldown, Java or Maven installation is not required.

The Floci test mounts the engine's Docker-compatible socket so it can launch real Lambda runtime containers, including pulling AWS's Node.js 22 runtime image. This gives Floci control of that engine: use a trusted local development engine, not a production daemon. Podman's socket is detected automatically; use `TERRABLE_DOCKER_SOCKET=/path/to/socket` for a nonstandard Docker socket (the path is on the engine host/VM). On Podman/SELinux hosts the emulator container alone disables SELinux labeling to connect to the socket. No host ports or real AWS credentials are used.

### Run the tests

```shell
# Fast Terraform contract tests with mocked AWS and Packager providers
make test

# Verify signed provider checksums for Linux AMD64 and ARM64 containers
make test-locks

# Check the real Bruno runner and stored assertions against a controlled HTTP peer
make test-bruno

# Deploy to Floci, inspect resources, run the Bruno collection, and tear it down
make test-floci

# Check provider locks and run all three suites (also used by CI)
make test-all
```

Set the container engine explicitly when both are installed:

```shell
TERRABLE_CONTAINER_ENGINE=podman make test-all
```

### Provider lock files

Both the root and Floci fixture lock files must contain the unpacked-package (`h1:`) checksums for `linux_amd64` (GitHub Actions/Intel) and `linux_arm64` (ARM containers, including Apple Silicon). Signed ZIP (`zh:`) checksums allow installation, but read-only init cannot save the platform's missing `h1:` checksum for subsequent validation. Keep `-lockfile=readonly` enabled in tests.

After changing provider versions, regenerate the platform checksums and synchronise the fixture:

```shell
./scripts/terraform.sh providers lock -platform=linux_amd64 -platform=linux_arm64
cp .terraform.lock.hcl tests/integration/floci/api_gateway/.terraform.lock.hcl
make test-locks
```

`scripts/test-provider-locks.sh` checks lockfile equality, then uses Terraform's [signed registry package verification](https://developer.hashicorp.com/terraform/cli/commands/providers/lock) in a disposable container to ensure neither architecture needs additional checksums. It downloads both architectures' packages without executing foreign binaries or modifying the checkout. `make test-all` runs this check before the suites.

### Bruno requests

`Terrable Testing/API Gateway V1` is the source of truth for the GET/POST/PUT requests and their status/body assertions. The harness runs these stored YAML files with the official [Bruno CLI container](https://github.com/usebruno/bruno/pkgs/container/cli), pinned for Intel and ARM in `.bruno-image`. It mounts the collection read-only, joins Floci's isolated network, and injects the newly deployed endpoint. There is no manual URL editing, host installation, custom image build or duplicated curl assertion logic.

The runner selects the `Test` environment. Its `expected_prefix` defaults to `bundled`; the code-update check overrides it to `updated`. The existing `Untitled.yml` request is preserved and excluded by selecting only the `API Gateway V1` folder.

To reuse the collection against an already-running, compatible API:

```shell
bash scripts/bruno.sh https://your-api.example/default/
```

The endpoint must be reachable **from the container**; `localhost` refers to that container, not your host. Set `TERRABLE_BRUNO_NETWORK` to join an existing Docker/Podman network when needed. Alternatively, open `Terrable Testing` in the optional Bruno desktop app, choose the `Test` environment, set its `base_url` to a reachable endpoint, and run the `API Gateway V1` folder. The disposable Floci test does not publish host ports or leave the API running.

JUnit results go to `.terrable/test-results/bruno/results.xml` for standalone runs, or `.terrable/test-results/floci/{bundled,updated}/results.xml` in the Floci flow. Override `TERRABLE_BRUNO_REPORT_DIR` to choose another output directory. CI preserves reports even when a later drift check fails. The runner returns a nonzero exit code on failed requests or assertions.

`make test-bruno` exercises the actual CLI against a small containerized HTTP fixture, including endpoint/prefix overrides and deliberately wrong bodies/statuses. Expected rejections print explicit `PASS` messages; detailed Bruno output is shown if a negative case unexpectedly succeeds or fails without its report. This checks the runner, not AWS behavior: `make test-floci` remains the deployed-API acceptance test.

### Floci lifecycle

The Floci integration test is intentionally disposable. Each run:

1. Builds the pinned test emulator, starts it on an isolated network, and verifies integration-timeout and Lambda-environment read-back through AWS CLI probes.
2. Applies the module through an ordinary consumer fixture.
3. Calls API Gateway V2 and V1 from a separate pinned AWS CLI container.
4. Verifies API identities, V1 root methods and Lambda configuration, then runs the stored Bruno GET/POST/PUT requests and assertions from a separate container.
5. Changes an imported TypeScript file in a disposable source copy and verifies both the deployed Lambda code hash and HTTP responses change.
6. Requires no-drift plans before and after the code update.
7. Destroys the infrastructure and removes its state, build artifacts, containers and network, retaining Bruno reports. Failure paths also attempt destroy and clean up the disposable environment.

The fixture intentionally uses a relative local module source to test this checkout, not a released version. Floci verifies the local integration contract; it is not treated as proof of complete AWS parity, particularly IAM enforcement.

The pinned Floci version can lose concurrent updates to a REST resource's method map, so the integration harness serializes apply/destroy operations with `-parallelism=1`. Normal module consumers retain Terraform's default parallelism.

The test emulator uses a [pinned Floci 1.7.0 compatibility build](tests/integration/floci/emulator/README.md). Its small source patch persists REST integration timeouts and omits empty Lambda environments; independent AWS CLI probes check these behaviors before deployment. The module hashes only configured route/integration fields for redeployment, excluding provider-generated metadata that can change during refresh. No-drift checks remain strict, and changing Lambda source alone does not redeploy the API.

Floci 1.7.0 also includes upstream Lambda runtime/code-volume fixes. The acceptance flow verifies GET/POST/PUT responses both before and after changing an imported TypeScript file, the changed deployed code hash, empty plans, and destruction. Set `TERRABLE_FLOCI_IMAGE` to evaluate a candidate upstream image with the same checks; remove the test-only patch once an upstream release passes the full flow.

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
- [x] API Gateway V1 REST API creation with root methods.
- [x] Callable V1 root routes backed by Lambda proxy integrations and a deployment stage.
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
