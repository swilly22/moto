SHELL := /bin/bash

SERVICE_NAME = "default"
TEST_NAMES = "*"

ifeq ($(TEST_SERVER_MODE), true)
	# Exclude parallel tests
	TEST_EXCLUDE := --ignore tests/test_acm --ignore tests/test_amp --ignore tests/test_awslambda --ignore tests/test_batch --ignore tests/test_dynamodb --ignore tests/test_ec2 --ignore tests/test_s3/ --ignore tests/test_sqs
	# Parallel tests will be run separate
	PARALLEL_TESTS := ./tests/test_acm/ ./tests/test_acmpca/ ./tests/test_amp/ ./tests/test_awslambda ./tests/test_batch ./tests/test_dynamodb ./tests/test_ec2 ./tests/test_s3/ ./tests/test_sqs
else
	TEST_EXCLUDE := --ignore tests/test_batch --ignore tests/test_dynamodb --ignore tests/test_ec2 --ignore tests/test_s3/ --ignore tests/test_sqs
	PARALLEL_TESTS := ./tests/test_batch ./tests/test_dynamodb ./tests/test_ec2 tests/test_s3/ ./tests/test_sqs
endif

TESTS := ./tests/
SERIAL_TESTS := ./tests/
XRAY_TESTS := ./tests/test_xray
ifdef TESTS_FILE
	# `make test-only TESTS_FILE=tests.txt` runs only the tests listed in the file (pytest ids, one per line),
	# each in the same run as below. A run that gets none of them is skipped. CI uses it for test impact.
	dirs_re = ^($(subst $() ,|,$(strip $(patsubst %/,%,$(patsubst ./%,%,$(filter-out --ignore,$(1)))))))/
	SPLIT_TESTS := grep -vE '$(call dirs_re,$(TEST_EXCLUDE))' $(TESTS_FILE) > $(TESTS_FILE).serial || true; \
		grep -E '^tests/test_xray/' $(TESTS_FILE) > $(TESTS_FILE).xray || true; \
		grep -E '$(call dirs_re,$(PARALLEL_TESTS))' $(TESTS_FILE) > $(TESTS_FILE).parallel || true
	TESTS := @$(TESTS_FILE)
	SERIAL_TESTS := @$(TESTS_FILE).serial
	XRAY_TESTS := @$(TESTS_FILE).xray
	PARALLEL_TESTS := @$(TESTS_FILE).parallel
	if_any = [ ! -s $(patsubst @%,%,$(1)) ] ||
	none_left_ok := || [ $$? -eq 5 ]
endif

init:
	@pip install -e .
	@pip install -r requirements-dev.txt

lint:
	@echo "Running ruff..."
	ruff check moto tests
	ruff format --check moto tests
	@echo "Running MyPy..."
	mypy --install-types --non-interactive

format:
	ruff format moto/ tests/
	ruff check --fix moto/ tests/

test-only:
	rm -f .coverage
	rm -rf cover
	$(SPLIT_TESTS)
	$(call if_any,$(SERIAL_TESTS)) pytest -sv -rs --cov=moto --cov-report xml $(SERIAL_TESTS) $(TEST_EXCLUDE)
	# https://github.com/aws/aws-xray-sdk-python/issues/196 - Run these tests separately without Coverage enabled
	$(call if_any,$(XRAY_TESTS)) pytest -sv -rs $(XRAY_TESTS)
	# Run tests that require a clean slate
	$(call if_any,$(TESTS)) pytest -sv --cov=moto --cov-report xml --cov-append $(TESTS) -m requires_clean_slate $(none_left_ok)
	# Run parallel tests - except those that require a clean slate
	$(call if_any,$(PARALLEL_TESTS)) MOTO_CALL_RESET_API=false pytest -sv --cov=moto --cov-report xml --cov-append -n 4 $(PARALLEL_TESTS) --dist loadscope -m "not requires_clean_slate" $(none_left_ok)

test: lint test-only

test_server:
	@TEST_SERVER_MODE=true pytest -sv --cov=moto --cov-report xml ./tests/

aws_managed_policies:
	scripts/update_managed_policies.py

implementation_coverage:
	./scripts/implementation_coverage.py
	git commit IMPLEMENTATION_COVERAGE.md -m "Updating implementation coverage" || true

cloudformation_coverage:
	./scripts/cloudformation_coverage.py
	git commit CLOUDFORMATION_COVERAGE.md -m "Updating CloudFormation coverage" || true

coverage: implementation_coverage cloudformation_coverage

scaffold:
	@pip install -r requirements-dev.txt > /dev/null
	exec python scripts/scaffold.py

int_test:
	@./scripts/int_test.sh
