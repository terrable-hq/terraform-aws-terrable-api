.PHONY: fmt test test-all test-aws-acm test-aws-authorizers test-aws-custom-domain test-floci test-locks test-unit test-pruning validate

fmt:
	./scripts/terraform.sh fmt -check -recursive

validate:
	./scripts/terraform.sh init -backend=false -lockfile=readonly
	./scripts/terraform.sh validate

test: test-unit

test-unit:
	./scripts/test-unit.sh
	$(MAKE) test-pruning

test-floci:
	./scripts/test-floci.sh

test-locks:
	bash ./scripts/test-provider-locks.sh

test-all: test-locks test-unit test-floci

test-pruning:
	python3 tests/integration/floci/prune_versions.py

test-aws-acm:
	./scripts/test-aws-acm.sh

test-aws-custom-domain:
	./scripts/test-aws-custom-domain.sh

test-aws-authorizers:
	./scripts/test-aws-authorizers.sh
