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
}
```

Add handlers to make the V2 API callable. Each handler is bundled once, deployed as a Lambda, and connected to its unauthenticated root methods through a shared Lambda proxy integration:

```hcl
module "example_api" {
  source = "../path/to/terrable"

  api_name = "example-api"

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

V2 routes are published automatically to the `$default` stage, so `api_endpoint` is callable without a stage suffix. V2 uses [Lambda payload format `1.0`](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-develop-integrations-lambda.html), preserving the existing `event.httpMethod`/`event.body` and proxy-response contract. API Gateway V2 does not require payload format `2.0`.

Set `api_gateway_v1 = {}` in the same module block to use a regional V1 REST API instead. V1 routes are published to the named `default` stage and `api_endpoint` includes `/default`. Packaging, runtime settings, IAM and logs are shared between both versions.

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
| `handlers` | `map(object)` | No | Handler sources and HTTP method-to-root-path mappings. Bundled and deployed for V1 or V2. |
| `build_directory` | `string` | No | Artifact directory; defaults to `.terrable/build`. |

Outputs:

| Name | Description |
| --- | --- |
| `api_id` | API Gateway API ID. |
| `api_endpoint` | V1 `default` stage URL, or the V2 API endpoint. `null` for V1 without routes; V2 retains its endpoint but is not callable without routes. |
| `execution_arn` | API Gateway execution ARN. |

Selecting V1 replaces the V2 API rather than upgrading it in place; review the plan before switching an existing deployment. Existing empty V2 APIs keep their identity and outputs. V2 handler declarations that were previously ignored now create Lambda resources and routes; review that plan when upgrading.

## Local development

### Requirements

- GNU Make.
- Docker or Podman with a running container engine.

Terraform, Floci, the AWS CLI and Bruno run in pinned, upstream container images; provider versions are recorded in the dependency lock files. There are no custom image builds or emulator source patches. A host Terraform, AWS CLI, Bruno, Node.js, Rolldown, Java or Maven installation is not required.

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

# Run just one independent deployment scenario
./scripts/test-floci.sh http-api
./scripts/test-floci.sh rest-api

# Check scenario selection, isolation and cleanup with a fake container engine
make test-scenarios

# Run all checks locally (CI runs the same checks in separate jobs)
make test-all
```

Set the container engine explicitly when both are installed:

```shell
TERRABLE_CONTAINER_ENGINE=podman make test-all
```

### Continuous integration

The `Test` workflow runs independent checks in parallel on pull requests and pushes to `main`. Integration tests use a two-entry matrix:

| Check | Coverage |
| --- | --- |
| Terraform tests | `make test-unit`: formatting, validation and module contract tests. |
| Integration tests (http-api) | Provision HTTP API/Lambda, independently verify identity, routes, integration and stage through AWS CLI, run Bruno requests, update Lambda source, check both refreshed plans and destroy. |
| Integration tests (rest-api) | Provision the REST API/Lambda, inspect AWS resources, run Bruno requests, update Lambda source, repeat verification, check both refreshed plans and destroy. |
| Test harness tests | `make test-bruno`, `make test-floci-plan`, `make test-preparation` and `make test-scenarios`: runner positive/negative cases, drift exemptions, concurrent image preparation, scenario isolation and failure cleanup. |
| Provider lock checks | `make test-locks`: verified provider checksums for Linux AMD64 and ARM64. |

Each job has its own runner; none waits for another check to pass. The matrix permits two concurrent scenarios with `fail-fast: false`, so one failure does not cancel the other. Each scenario owns its Floci instance, network, state and reports; its lifecycle remains sequential. Reports and plans are uploaded as `integration-results-http-api` and `integration-results-rest-api`, even on failure. The harness tests use a pinned upstream Node/Bash image without a Docker socket; no host Node installation or custom image build is required.

`make test-floci` (or `scripts/test-floci.sh` with no argument) runs both scenarios sequentially locally, allowing reuse of local images and the optional provider cache. `make test-all` remains the complete local entry point. New matrix entries should represent independent deployment configurations, with many assertions per deployment rather than a deployment per HTTP request.

If branch protection requires the former `Integration tests` or `Terraform and Floci` check, replace that requirement with the corresponding names above. Both integration matrix checks should be required.

### Integration test performance

Before starting the disposable environment, the harness pulls missing Floci, Terraform, AWS CLI and Bruno images concurrently. Images already present are reused; every pull must succeed, and all pulls are awaited even if one fails. No custom image is built. `make test-preparation` checks concurrency, cached-image reuse and failure propagation without a real engine or network inside the test container.

CI caches only Terraform provider packages, keyed by runner OS/architecture, Terraform version and all provider lock files. Matrix jobs can restore the same cache into separate runner-local directories; they never write to a shared live provider directory. `terraform init -lockfile=readonly` still verifies packages against the committed checksums. State, plans, source copies and Lambda build artifacts remain disposable. The independent provider-lock job still verifies signed registry packages for both architectures.

GitHub-hosted jobs have [separate fresh runners](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job): pulling images in a preparation job does not preload the matrix runners. A `docker save` archive could be cached or uploaded and then downloaded and loaded by each job, but that adds serialization, transfer and load costs (and a preparation dependency on cold runs). We retain concurrent direct pulls per job until measurements justify an image archive. Docker build-layer caches are not a substitute for loading these upstream runtime images. No separate preparation job gates the matrix.

Local provider caching is optional:

```shell
TERRABLE_PROVIDER_CACHE_DIR="$PWD/.terrable/provider-cache" make test-floci
```

Use a separate cache directory for concurrently running local lifecycles: Terraform does not guarantee concurrent writes to a shared plugin cache. The cache is an optimization, not a prerequisite; omit the variable to install providers afresh.

Phase durations and total elapsed seconds are printed and saved to `.terrable/test-results/floci/<scenario>/timings.tsv`, alongside the plans and Bruno reports uploaded by CI. Compare cold and warm runs separately. Both scenarios inspect AWS resources, run Bruno before and after a source/hash update, and inspect both refreshed plans. Each scenario requires destroy, and apply/destroy retain `-parallelism=1` for the known Floci race.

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

### Bruno requests

`Terrable Testing/API Gateway V1` is the source of truth for the GET/POST/PUT requests and their status/body assertions. Both API versions reuse these requests unchanged; the folder keeps its existing name. The harness runs these stored YAML files with the official [Bruno CLI container](https://github.com/usebruno/bruno/pkgs/container/cli), pinned for Intel and ARM in `.bruno-image`. It mounts the collection read-only, joins Floci's isolated network, and injects the newly deployed endpoint. There is no manual URL editing, host installation, custom image build or duplicated curl assertion logic.

The runner selects the `Test` environment. Its `expected_prefix` defaults to `bundled`; the code-update check overrides it to `updated`. The existing `Untitled.yml` request is preserved and excluded by selecting only the `API Gateway V1` folder.

To reuse the collection against an already-running, compatible API:

```shell
bash scripts/bruno.sh https://your-api.example/default/
```

The endpoint must be reachable **from the container**; `localhost` refers to that container, not your host. Set `TERRABLE_BRUNO_NETWORK` to join an existing Docker/Podman network when needed. Alternatively, open `Terrable Testing` in the optional Bruno desktop app, choose the `Test` environment, set its `base_url` to a reachable endpoint, and run the `API Gateway V1` folder. The disposable Floci test does not publish host ports or leave the API running.

JUnit results go to `.terrable/test-results/bruno/results.xml` for standalone runs, or `.terrable/test-results/floci/<scenario>/{bundled,updated}/results.xml` in the Floci flow. Override `TERRABLE_BRUNO_REPORT_DIR` to choose another output directory. CI preserves reports even when a later drift check fails. The runner returns a nonzero exit code on failed requests or assertions.

`make test-bruno` exercises the actual CLI against a small containerized HTTP fixture, including endpoint/prefix overrides and deliberately wrong bodies/statuses. Expected rejections print explicit `PASS` messages; detailed Bruno output is shown if a negative case unexpectedly succeeds or fails without its report. This checks the runner, not AWS behavior: `make test-floci` remains the deployed-API acceptance test.

### Floci lifecycle

The Floci integration scenarios are intentionally disposable. `http-api` provisions V2 and `rest-api` provisions V1; each runs the complete Lambda lifecycle:

1. Starts the pinned, unmodified Floci 1.7.0 image on an isolated network.
2. Applies the module through an ordinary consumer fixture.
3. Calls the selected API Gateway version from a separate pinned AWS CLI container.
4. Verifies API identity, root methods/routes and Lambda configuration (plus V2 integration bindings, payload format and automatic stage), then runs the stored Bruno GET/POST/PUT requests and assertions from a separate container.
5. Changes an imported TypeScript file in a disposable source copy and verifies both the deployed Lambda code hash and HTTP responses change.
6. Checks plans before and after the code update for unexpected drift, with only the exact Floci read-back exceptions below.
7. Destroys the infrastructure and removes its state, build artifacts, containers and network, retaining Bruno reports. Failure paths also attempt destroy and clean up the disposable environment.

The fixture intentionally uses a relative local module source to test this checkout, not a released version. Floci verifies the local integration contract; it is not treated as proof of complete AWS parity, particularly IAM enforcement.

The pinned Floci version can lose concurrent updates to a REST resource's method map, so the integration harness serializes apply/destroy operations with `-parallelism=1`. Normal module consumers retain Terraform's default parallelism.

#### Known Floci limitations

Stock Floci 1.7.0 emits payload `2.0` for HTTP API Lambda calls even when the integration requests `1.0` ([upstream implementation](https://github.com/floci-io/floci/blob/1.7.0/src/main/java/io/github/hectorvent/floci/services/apigateway/ApiGatewayExecuteController.java)). The HTTP fixture alone accepts either event shape. The production module keeps payload `1.0`, and independent AWS CLI inspection checks that setting. HTTP tests prove routing, invocation and source updates, but do not prove payload `1.0` delivery; that and IAM enforcement still need real AWS verification. The V1 fixture and Bruno assertions remain unchanged.

After a successful apply, stock Floci can produce two differences on the next Terraform plan:

- For the REST fixture's GET/POST/PUT integrations, Floci omits `timeoutInMillis` from its response; the provider reads `0`, so Terraform proposes restoring the default `timeout_milliseconds = 29000`.
- For `TestHandler` in either fixture, Floci returns an empty Lambda environment, so Terraform proposes removing the empty block when no variables were configured.

`tests/integration/floci/check-plan.cjs` inspects Terraform's JSON plan without modifying it or the state. It permits only these exact in-place value transitions on the named fixture resources, with every other attribute unchanged and no unknown planned values. Resource creation/deletion/replacement, API redeployment, real environment variables, other timeout values, changed code or bindings, output changes and plan errors still fail. Every accepted exception is printed explicitly as `KNOWN FLOCI LIMITATION`; the result is **no unexpected drift**, not proof of a clean AWS plan. These two read-back behaviours remain unverified against real AWS.

The assertion and its regression tests reuse Node inside the existing Bruno image. Run `make test-floci-plan` for the focused checks; `make test-floci` and `make test-all` include them. The full lifecycle still independently checks AWS APIs and invokes the real Lambda runtime through Bruno before and after a source update. Plan JSON and Bruno reports are retained under `.terrable/test-results/floci/`.

Set `TERRABLE_FLOCI_IMAGE` to evaluate another upstream image with the same lifecycle and assertions. A clean plan also passes; remove the corresponding exception when a pinned upstream release no longer needs it. Production module resources have no emulator-specific settings or `ignore_changes`. The REST deployment fingerprint still hashes only configured route/integration fields, so Lambda source changes alone do not redeploy the API.

Follow-up: [investigate the read-back differences and remove these exemptions (#3)](https://github.com/terrable-hq/terraform-aws-terrable-api/issues/3). Re-applying does not resolve them because Floci returns the same incompatible response shapes. The intended eventual check remains a normal refreshed `terraform plan -detailed-exitcode` returning `0`, not `-refresh=false` or filtered state.

**Runtime validation (31/08/2026):** both complete stock-Floci HTTP and REST lifecycles pass locally on Colima/Docker, including updated Lambda responses, both plans per scenario with the explicit exceptions, and destroy. The HTTP fixture uses the payload adapter described above. A prior macOS/Podman run failed after updating the already-invoked Lambda: Floci logged `java.io.IOException: Broken pipe` while stopping/relaunching the runtime container, and the next Bruno request returned HTTP 502. That HTTP failure is not exempted; Docker is the verified local path. This local result does not establish a new Linux CI result.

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
- [x] Disposable Floci deployment with independent AWS CLI verification.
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
