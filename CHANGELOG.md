# Changelog

## 02/01/2027

- Upgrade local and CI tests to Floci 2.8.0. Run `./scripts/test-floci.sh resource-groups` to verify deployment tags, the saved Resource Group query and membership before and after Terraform repairs a changed Lambda tag.

## 16/12/2026

- Create SQS queues by default with `orders = {}`. Connect an existing queue with `managed = false` and `queue_arn`.
- Reject duplicate managed SQS queue names during planning, including collisions with automatic standard and FIFO dead-letter queues.
- Exercise SQS messages and scheduled invocations before and after a source change in Node.js, Rust, Go, Python, Ruby, Java and .NET using the same containerised toolchains as the HTTP tests.
- Verify queue acknowledgement, FIFO order and deduplication, paused backlogs and caller-owned queue detachment while a shared HTTP endpoint stays available.
- Check whole-batch retries, partial failures and delivery of the original failed message to its dead-letter queue.

## 15/12/2026

- Update the local and CI emulator to Floci 2.7.0. Verify HTTP method precedence, REST parameter renames, greedy paths and preflight headers, and destroy CORS and authorizer resources directly through Terraform.
- Require clean plans after REST and authorizer updates, verify SQS mapping ARNs, and confirm the function name and duration behind each HTTP 500 timeout response.
- Clean up each run's Lambda code volumes and leave retained deployments untouched if a Docker network name is already taken.
- Select a runtime per handler or Lambda authorizer, with source-based defaults for Node.js, Go, Rust, Python, Ruby, Java and .NET. Package Python and Ruby helpers or assets with `include`.
- Require Packager 0.4.x for Node.js and Rust. Existing source paths still work, and handlers and Lambda authorizers can select named exports with `>>`. Update older provider pins and Node 20 runtimes before upgrading.
- Run the same Floci deployment, configuration, HTTP, source-update and teardown checks for all seven languages in CI and locally. Compiled handlers build in containers, including .NET 10 and Java 21.

## 13/12/2026

- Accept Rust Cargo binary sources alongside JavaScript and TypeScript handlers. Each `.rs` function uses `provided.al2023` and `bootstrap`, while Node.js handlers retain the configured runtime.
- Allow Packager 0.3.x for Rust builds and retain 0.2.0 compatibility for Node.js applications. Cover mixed runtimes and a nested HTTP route in Terraform tests.

## 26/09/2026

- Support HTTP V2 and REST V1 static and nested paths, named parameters such as `/threads/{id}`, and terminal greedy routes such as `/files/{proxy+}`. REST paths support up to 16 segments with shared parents and validation for conflicting variable children.
- Allow the same HTTP method at distinct paths, reject ambiguous or malformed route declarations, and scope Lambda invoke permissions to route paths while preserving existing root identities. Add per-path REST preflight responses and stable method/resource identities across parameter renames.
- Cover routing edge cases, authorization, CORS, permissions and stable parameter-rename identities with Terraform contracts. Independently verify deployed routes, REST resource trees, removal/addition and redeployment through Floci API inspection and HTTP requests; retain strict parameter-shape, rename, header and method-precedence checks in opt-in AWS lifecycles for emulator gaps.
- Prepare the pinned AWS CLI image before integration deployments and fall back to AWS's official Docker Hub mirror with the same digest when public ECR pulls fail. Keep test assertions single-attempt so registry throttling cannot hide test failures.

## 13/09/2026

- Create managed FIFO SQS inputs with optional content-based deduplication, generated FIFO names and matching automatic dead-letter queues.
- Configure FIFO deduplication scope and throughput limits, validate their combinations, and apply the same settings to automatic FIFO dead-letter queues.
- Validate FIFO names, batch limits and dead-letter queue types; cover deployed FIFO attributes and message delivery in the Floci fixture.

## 06/09/2026

- Add independent rate/cron schedules with optional JSON payloads, enablement, deployment-tagged EventBridge rules and rule-scoped Lambda invoke permissions. Handlers can omit HTTP routes and keep their lifecycle when schedules are removed.
- Cover scheduled resources and actual timer delivery with Terraform contract tests and an independent AWS CLI Floci scenario in CI.
- Support SQS-triggered handlers without HTTP routes, using managed standard queues or caller-owned standard/FIFO queue ARNs.
- Add queue-scoped consumption permissions, timeout-aware visibility defaults, batching, partial batch responses, concurrency controls, and optional dead-letter redrive configuration. Reserve the `sqs` inline policy name alongside `logs`.
- Configure named SQS inputs inside each handler, default to caller-owned queues (`managed = false`), and expose structured queue, DLQ and mapping identifiers by handler/input name.
- Create an optional managed dead-letter queue when a receive limit is configured, with explicit references supported for caller-owned DLQs.
- Expose handler and Lambda-authorizer function, execution-role and log-group identifiers, plus API authorizer IDs, for caller-owned integrations and monitoring.
- Add focused Terraform contracts and independently verify queue configuration, message delivery, no drift and cleanup in a disposable Floci scenario.
- Require authorized GET, POST and DELETE requests to return the expected handler marker on both API versions, rather than accepting any successful response.
- Rename the shared V1/V2 Bruno folder to `API Requests`, remove the empty placeholder, and cover empty, JSON and Unicode payloads with exact response and content-type assertions.
- Retain CORS reports separately from the shared API request results.
- Pair Bruno timeout failures with successful short calls to the same handlers so broken handler startup cannot masquerade as timeout coverage.

## 05/09/2026

- Keep Floci scenario setup, assertions and emulator workarounds beside their Terraform fixtures; select each scenario once in the shared lifecycle runner.
- Retain state and the emulator after any failed fixture teardown, with focused failure-path regression coverage.

## 04/09/2026

- Add optional managed or existing public custom domains for REST and HTTP APIs, with root or single-segment base-path mappings to the deployed stage.
- Reuse managed or existing ACM certificates, validate certificate Regions and incompatible domain settings, and expose DNS alias targets and mapped HTTPS URLs.
- Add focused Terraform contracts and an opt-in real-AWS custom-domain lifecycle covering independent API mapping inspection, HTTPS requests, no-drift planning, and cleanup.
- Support handler authorization defaults and inline HTTP method overrides while retaining method-to-path shorthand, explicit public methods, and existing handler identities.
- Add reusable Cognito authorizers for HTTP and REST APIs, caller-owned pool/client references, route scopes, and REST redeployment when authorization changes.
- Add first-class Lambda authorizer functions with shared packaging, IAM and environment defaults, API-specific request/token modes, configurable identity sources and caching, and authorizer-scoped invocation permissions.
- Add authorization contract tests, independent Floci inspection and Bruno allow/deny/update scenarios, plus an opt-in real-AWS lifecycle for Cognito token validation, Lambda modes and caching. Document pinned emulator gaps and retain recovery state when cleanup fails.

## 03/09/2026

- Allow callers to choose either a module-managed DNS-validated ACM certificate or an existing certificate ARN, with validation that prevents mixed or empty modes.
- Create managed certificate validation records only in an explicitly selected caller-owned Route53 zone, apply deployment tags, and expose the certificate ARN and managed domain name for later custom-domain configuration.
- Add focused Terraform contracts plus an opt-in real-AWS lifecycle that independently verifies ACM issuance and the Route53 validation CNAME, requires a no-drift plan, and cleans up the deployed resources.
- Add one shared CORS policy for V2 HTTP and V1 REST APIs, covering origins, methods, request and exposed headers, credentials, and preflight cache age while preserving omission behavior.
- Configure native V2 CORS and managed V1 root preflight responses; document Lambda proxy response ownership and verify the supported Floci control-plane and HTTP behavior through AWS CLI and Bruno.

## 02/09/2026

- Allow handlers to select independent Lambda timeouts, with a module-wide fallback and the existing 3-second default when neither scope is configured.
- Validate global and per-handler timeout values as whole seconds across AWS Lambda's inclusive 1-900 second range.
- Exercise mixed deployed timeouts in a dedicated Floci scenario: independently inspect both Lambda configurations, then use Bruno to prove five-second handlers fail through API Gateway at their 2- and 3-second limits.
- Add sensitive module-wide and handler-specific Lambda environment-variable maps, with handler values overriding matching global keys and no environment block when both maps are empty.
- Verify shared, overridden and isolated values in a three-handler Floci deployment through independent Lambda inspection and HTTP behaviour before and after a no-drift update.

## 01/09/2026

- Allow one module-wide `log_retention_days` setting to control every automatically managed handler log group, while preserving 14 days as the default and Lambda-owned log streams.
- Support `REGIONAL`, `EDGE`, and `PRIVATE` endpoint configuration for V1 REST APIs while keeping Regional as the default and V2 HTTP APIs Regional-only. Private APIs require caller-owned VPC endpoint IDs and a valid resource policy and use dual-stack addressing.
- Verify callable Regional and edge-optimized V1 APIs and the V2 protocol through a separate pinned AWS CLI container before exercising their HTTP behaviour.
- Allow callers to select the AWS Lambda runtime shared by their handlers, defaulting to `nodejs24.x` and leaving runtime support decisions to AWS rather than a module-owned allow-list.
- Add deployment-wide and handler-specific managed and inline IAM application policies while preserving Terrable-owned execution roles, trust, and narrowly scoped logging permissions.
- Validate inline policy JSON and names, reject global/local key collisions, reserve the built-in `logs` policy name, and deduplicate repeated managed policy ARNs per handler role.
- Exercise IAM policies as a normal Floci integration scenario on every pull request: independently inspect every role, then use the stored Bruno collection to invoke three handlers and prove their global/local managed and inline allow/deny decisions before teardown.

## 31/08/2026

- Group every deployment under a reserved `terrable:deployment` tag and, by default, a regional AWS Resource Group. Apply caller tags to all taggable API Gateway, Lambda, IAM and CloudWatch resources, expose the group identity, and allow unsupported emulators to disable grouping as one coherent feature.
- Make V2 HTTP APIs callable with bundled root handlers, per-handler IAM/logs, scoped Lambda permissions and automatic `$default` stage deployment. V2 uses its native payload 2.0 event contract; V1 behaviour and empty V2 APIs are preserved.
- Verify both API versions through the same consumer-visible lifecycle: deploy, call GET/POST/PUT, update imported source, require updated responses, and destroy. Remove resource-shape assertions, plan exceptions and tests of the test harness.
- Run HTTP and REST integration scenarios independently in CI, retain their Bruno reports, and keep `make test-all` as the complete local check.
- Cache verified provider packages in CI and retain signed provider-lock coverage for Linux AMD64 and ARM64.
- Document the verified Colima/Docker lifecycle and the separate Podman Lambda-restart failure.

## 30/08/2026

- Prevented unnecessary API Gateway deployments by hashing configured route and handler bindings instead of provider-generated resource metadata.
- Use the unmodified, pinned Floci 1.7.0 image: removed the custom Java/Maven build, source patch and emulator-specific probes. Plan checks explicitly allow only the fixture's missing default integration timeout and empty Lambda environment read-back differences; focused regression tests reject unrelated drift, and production resources are unchanged.
- Documented a stock-Floci native runtime failure on macOS/Podman after Lambda code updates (Docker `Broken pipe`, HTTP 502). The HTTP assertion remains enabled; the full stock-image lifecycle is not yet green.
- Clarified Bruno negative-test output: expected response rejections now print explicit passes instead of misleading failure summaries.
- Fixed read-only Terraform validation on Linux AMD64 CI by adding verified AWS and Packager checksums to both provider lock files. Added a cross-architecture lockfile check and documented regeneration for AMD64/ARM64 contributors.
- Run the stored Bruno YAML requests against the deployed Floci API using a pinned official CLI container; contributors need no host Bruno or Node.js installation. Preserve existing collection content and keep HTTP assertions in the request files.
- Added positive/negative Bruno runner checks, JUnit reports retained in CI, and endpoint/environment injection for disposable deployments.
- Added an API Gateway V1 option that creates a REST API and validated root methods from handler HTTP declarations, with independent Floci verification.
- Bundle JavaScript/TypeScript handlers with the self-contained Packager 0.2.0 provider, without a separate Node.js or Rolldown installation. Artifacts use a configurable `.terrable/build` directory.
- Deploy V1 handlers as Node.js Lambdas with per-handler execution roles and logs, root-scoped invocation permissions, proxy integrations and a callable `default` stage.
- Added Floci HTTP and imported-source update checks, unexpected-drift checks and disposable cleanup. The test requires the local container-engine socket to launch Lambda runtimes.

## 29/08/2026

- Established the initial Terrable module foundation with API Gateway v2 provisioning, focused Terraform contract tests, Floci-backed integration testing, continuous integration, and contributor documentation.
