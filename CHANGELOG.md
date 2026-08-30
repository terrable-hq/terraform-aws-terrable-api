# Changelog

## 30/08/2026

- Prevented unnecessary API Gateway deployments by hashing configured route and handler bindings instead of provider-generated resource metadata.
- Fixed Floci acceptance read-back using a pinned, test-only 1.7.0 source build: REST integration timeouts persist and empty Lambda environments are omitted. Added independent AWS CLI regression probes without relaxing no-drift checks or changing module resources.
- Clarified Bruno negative-test output: expected response rejections now print explicit passes instead of misleading failure summaries.
- Fixed read-only Terraform validation on Linux AMD64 CI by adding verified AWS and Packager checksums to both provider lock files. Added a cross-architecture lockfile check and documented regeneration for AMD64/ARM64 contributors.
- Run the stored Bruno YAML requests against the deployed Floci API using a pinned official CLI container; contributors need no host Bruno or Node.js installation. Preserve existing collection content and keep HTTP assertions in the request files.
- Added positive/negative Bruno runner checks, JUnit reports retained in CI, and endpoint/environment injection for disposable deployments.
- Added an API Gateway V1 option that creates a REST API and validated root methods from handler HTTP declarations, with independent Floci verification.
- Bundle JavaScript/TypeScript handlers with the self-contained Packager 0.2.0 provider, without a separate Node.js or Rolldown installation. Artifacts use a configurable `.terrable/build` directory.
- Deploy V1 handlers as Node.js Lambdas with per-handler execution roles and logs, root-scoped invocation permissions, proxy integrations and a callable `default` stage.
- Added Floci HTTP and imported-source update checks, strict drift checks and disposable cleanup. The test requires the local container-engine socket to launch Lambda runtimes.

## 29/08/2026

- Established the initial Terrable module foundation with API Gateway v2 provisioning, focused Terraform contract tests, Floci-backed integration testing, continuous integration, and contributor documentation.
