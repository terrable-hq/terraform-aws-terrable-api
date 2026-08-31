.PHONY: fmt test test-all test-bruno test-floci test-floci-plan test-preparation test-scenarios test-locks test-unit validate

fmt:
	./scripts/terraform.sh fmt -check -recursive

validate:
	./scripts/terraform.sh init -backend=false -lockfile=readonly
	./scripts/terraform.sh validate

test: test-unit

test-unit:
	./scripts/test-unit.sh

test-floci: test-floci-plan
	./scripts/test-floci.sh

test-floci-plan:
	bash ./scripts/test-floci-plan.sh

test-preparation:
	bash ./scripts/test-preparation.sh

test-scenarios:
	bash ./scripts/test-preparation.sh scenarios

test-bruno:
	bash ./scripts/test-bruno.sh

test-locks:
	bash ./scripts/test-provider-locks.sh

test-all: test-locks test-unit test-bruno test-preparation test-scenarios test-floci
