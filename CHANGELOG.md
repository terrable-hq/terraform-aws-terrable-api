# Changelog

## 30/08/2026

- Fixed read-only Terraform validation on Linux AMD64 CI by adding verified AWS and Packager checksums to both provider lock files. Added a cross-architecture lockfile check and documented regeneration for AMD64/ARM64 contributors.
- Run the stored Bruno YAML requests against the deployed Floci API using a pinned official CLI container; contributors need no host Bruno or Node.js installation. Preserve existing collection content and keep HTTP assertions in the request files.
- Added positive/negative Bruno runner checks, JUnit reports retained in CI, and endpoint/environment injection for disposable deployments. Existing Floci drift blockers remain visible.
- Added an API Gateway V1 option that creates a REST API and validated root methods from handler HTTP declarations, with independent Floci verification.
- Bundle JavaScript/TypeScript handlers with the self-contained Packager 0.2.0 provider, without a separate Node.js or Rolldown installation. Artifacts use a configurable `.terrable/build` directory.
- Deploy V1 handlers as Node.js Lambdas with per-handler execution roles and logs, root-scoped invocation permissions, proxy integrations and a callable `default` stage.
- Added Floci HTTP and imported-source update checks, strict drift checks and disposable cleanup. The test requires the local container-engine socket; its no-drift gate currently exposes Floci integration-timeout and empty-environment discrepancies.

## 29/08/2026

- Established the initial Terrable module foundation with API Gateway v2 provisioning, focused Terraform contract tests, Floci-backed integration testing, continuous integration, and contributor documentation.
