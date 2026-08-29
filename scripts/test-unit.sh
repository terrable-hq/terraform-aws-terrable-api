#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$terrable_root"

if ! cmp -s .terraform.lock.hcl tests/integration/floci/api_gateway/.terraform.lock.hcl; then
  echo "The root and Floci integration provider lock files must match." >&2
  exit 1
fi

./scripts/terraform.sh init -backend=false -lockfile=readonly
./scripts/terraform.sh fmt -check -recursive
./scripts/terraform.sh validate
./scripts/terraform.sh test -test-directory=tests/unit
