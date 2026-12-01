# Makefile — central management for github.com/inful/lefthooks.
#
# Targets:
#   make help            — list targets
#   make test            — run the commit-msg test suite
#   make validate        — lefthook validate the central config
#   make dump            — print the merged config as JSON
#   make install-into REPO=/path/to/consumer
#                        — install shared hooks into one consumer
#   make install-all     — install shared hooks into all known consumers
#                          (override CONSUMERS=... to use a different list)

# Where the consumer repos live. The default is the layout of a developer
# who keeps the repos under ~/Code/github.com/<org>/; override it (or the
# whole list) for a different machine:
#   make install-all REPOS_DIR=/somewhere/else
#   make install-all CONSUMERS='/path/to/a /path/to/b'
REPOS_DIR ?= $(HOME)/Code/github.com/inful
CONSUMERS ?= \
	$(REPOS_DIR)/deeplink \
	$(REPOS_DIR)/docbuilder \
	$(REPOS_DIR)/docbuilder-daemon-decompose \
	$(REPOS_DIR)/mreview \
	$(REPOS_DIR)/readeckorator \
	$(REPOS_DIR)/repo-mr-file

.PHONY: help test validate dump install-into install-all

help:
	@echo "Targets:"
	@echo "  make test                                Run the test suites"
	@echo "  make validate                            Validate the central lefthook config"
	@echo "  make dump                                Print the merged config as JSON"
	@echo "  make install-into REPO=/path/to/consumer Install shared hooks into one consumer"
	@echo "  make install-all                         Install shared hooks into all known consumers"
	@echo "                                           (REPOS_DIR=... CONSUMERS=... to override)"

test:
	@bash tests/check-conventional-commit_test.sh
	@bash tests/check-glob_test.sh
	@bash tests/check-hooks_test.sh

validate:
	@command -v lefthook >/dev/null 2>&1 || { echo "lefthook not on PATH"; exit 1; }
	@lefthook validate

dump:
	@command -v lefthook >/dev/null 2>&1 || { echo "lefthook not on PATH"; exit 1; }
	@lefthook dump

install-into:
	@if [ -z "$${REPO:-}" ]; then \
		echo "Usage: make install-into REPO=/path/to/consumer"; \
		exit 2; \
	fi
	@bash bin/install-into.sh "$${REPO}"

install-all:
	@for c in $(CONSUMERS); do \
		echo ""; \
		echo "==> $$c"; \
		bash bin/install-into.sh "$$c" || exit 1; \
	done