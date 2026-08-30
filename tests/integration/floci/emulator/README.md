# Test-only Floci compatibility build

This directory owns the emulator used by `make test-floci`, not the Terraform
module's AWS configuration. Contributors still need only Docker/Podman and Make;
Java and Maven run inside the build container.

`Dockerfile` builds Floci 1.7.0 from commit
`75c8cfc4d93b62063b6a435dff0fc77df180ff84`, verifies the source archive's SHA-256,
and pins the build/runtime images by digest. It retains upstream's Docker-socket
permission handling and drops to the unprivileged `floci` user. The first build
downloads Maven dependencies; subsequent builds reuse container layers.
The build compiles the application, not Floci's full upstream test suite; this
repository owns the focused AWS CLI probes and end-to-end acceptance checks.

`readback.patch` fixes two upstream wire-contract gaps:

- Store and return REST integration `timeoutInMillis`, including the default
  29000 ms and PATCH updates.
- Omit Lambda `Environment` when its variable map is empty, while preserving
  configured variables.

The patch changes the emulator itself. There is no response-rewriting proxy,
Terraform state editing, `ignore_changes`, or relaxed no-drift assertion.
Floci 1.7.0 also includes upstream Lambda runtime/code-volume fixes needed when
the acceptance test updates an already-invoked function.

`../check-readback.sh` verifies create/update/read behavior through an independent
AWS CLI container before deploying the Terraform fixture. The main harness then
invokes the stored Bruno requests, requires empty plans before and after an
imported-source change, checks the changed Lambda code hash and response, and
destroys the deployment.

To evaluate a future upstream image without building this one:

```sh
TERRABLE_FLOCI_IMAGE=your-pinned-candidate-image make test-floci
```

Remove this build and patch once an upstream image passes both the read-back
probes and the complete lifecycle unchanged. The override does not skip any
checks. This patched image is a local test dependency, not an upstream release
or a production deployment artifact.
