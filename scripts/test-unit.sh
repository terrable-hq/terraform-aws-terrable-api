#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

cd "$terrable_root"

for terrable_fixture in api_gateway http_api; do
  if ! cmp -s .terraform.lock.hcl "tests/integration/floci/$terrable_fixture/.terraform.lock.hcl"; then
    echo "The root and $terrable_fixture provider lock files must match." >&2
    exit 1
  fi
done

./scripts/terraform.sh init -backend=false -lockfile=readonly -test-directory=tests/unit
./scripts/terraform.sh fmt -check -recursive
./scripts/terraform.sh validate
./scripts/terraform.sh test -test-directory=tests/unit
