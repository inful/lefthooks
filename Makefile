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

.PHONY: help test test-renovate validate dump install-into install-all bump-consumers

help:
	@echo "Targets:"
	@echo "  make test                                Run the test suites"
	@echo "  make test-renovate                       Check that the Renovate preset moves both pins"
	@echo "  make validate                            Validate the central lefthook config"
	@echo "  make dump                                Print the merged config as JSON"
	@echo "  make install-into REPO=/path/to/consumer Install shared hooks into one consumer"
	@echo "  make install-all                         Install shared hooks into all known consumers"
	@echo "                                           (REPOS_DIR=... CONSUMERS=... to override)"

test:
	@bash tests/check-conventional-commit_test.sh
	@bash tests/check-glob_test.sh
	@bash tests/check-hooks_test.sh

# The preset of the consumers is the automation that moves the pin of the
# shared config in six repositories. It needs node and a GitHub token, so
# it is a target of its own and not part of "make test".
test-renovate:
	@bash tests/check-renovate-preset.sh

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

# Set the version of the shared config in the consumers:
#   make bump-consumers VERSION=v0.7.0
#
# It rewrites the pin in the lefthook.yml and in the workflow of every
# consumer and prints what it changed. The commit and the pull request
# are left to the developer: every consumer is a repository of its own.
bump-consumers:
	@if [ -z "$(VERSION)" ]; then \
		echo "Usage: make bump-consumers VERSION=v0.7.0"; \
		exit 2; \
	fi; \
	for c in $(CONSUMERS); do \
		[ -f "$$c/lefthook.yml" ] || continue; \
		echo ""; \
		echo "==> $$c"; \
		sed -i.bak 's|ref: v[0-9][0-9.]*|ref: $(VERSION)|' "$$c/lefthook.yml"; \
		rm -f "$$c/lefthook.yml.bak"; \
		w="$$c/.github/workflows/lefthook-validate.yml"; \
		if [ -f "$$w" ]; then \
			sed -i.bak 's|consumer-validate.yml@v[0-9][0-9.]*|consumer-validate.yml@$(VERSION)|' "$$w"; \
			rm -f "$$w.bak"; \
			if grep -qE 'consumer-validate.yml@[0-9a-f]{40}' "$$w"; then \
				echo "  NOTE: the workflow pins a commit, not a tag — update it by hand"; \
			fi; \
		fi; \
		git -C "$$c" diff --stat; \
	done