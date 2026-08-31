# Changelog

## 31/08/2026

- Make V2 HTTP APIs callable with the same bundled root handlers, per-handler IAM/logs and scoped Lambda permissions as V1. Publish routes automatically at the existing endpoint using payload format 1.0; retain empty-API behavior and validate root paths for both versions. Previously ignored V2 handlers now deploy resources.
- Extend V2 Floci acceptance to inspect routes, integrations and stages, invoke the existing Bruno requests, and verify source updates and refreshed plans. Document the emulator payload limitation separately from production behavior.
- Run HTTP API provisioning and the complete REST API/Lambda lifecycle in separate parallel CI matrix jobs, with isolated state/emulators, scenario-specific reports and failure-path regression tests. Keep both scenarios in the default local test command and document why image pulls remain local to each runner.
- Prepare missing integration-test images concurrently and cache verified provider packages in CI (optional locally), without caching test state or relaxing lifecycle assertions. Add preparation failure-path tests and retained per-phase timing reports to guide further performance work.
- Split CI into parallel Terraform tests, Integration tests, Test harness tests and Provider lock checks, with separate failure reporting and retained integration reports/plans. Keep `make test-all` as the complete local test command.
- Keep stock Floci and confine its two known read-back exemptions to test assertions, with explicit explanations and regression coverage rejecting unrelated drift. Track restoring strictly empty plans in [#3](https://github.com/terrable-hq/terraform-aws-terrable-api/issues/3).
- Document the verified Colima/Docker lifecycle and the separate, non-exempted Podman Lambda-update failure; no custom emulator image or production workaround is required.
- Fix the containerized Terraform runner on macOS Bash when Docker needs no user-identity arguments.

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
