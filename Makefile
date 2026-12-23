# =============================================================================
# FILE        : Makefile
# PURPOSE     : One memorable entry point for lint, test and secret scan, so
#               local runs and CI run exactly the same commands.
# USAGE       : make help | make install-hooks | make lint | make test | make scan
# PREREQUISITES: GNU make, plus the tools listed in README.md ("Install").
# INPUTS      : Files tracked by git in this repository.
# OUTPUTS     : Exit code 0 on success, non-zero if any check fails.
# EXAMPLE OUTPUT:
#   $ make help
#   help	Show targets
#   install-hooks	Install the git pre-commit hook into this clone
#   lint	Run every linter on every tracked file
#   test	Run tests (bats) if a tests/ folder exists
#   scan	Scan the working tree and history for secrets
#
#   $ make test        (no tests/ folder yet)
#   no tests yet
#
#   $ make lint        (run where pre-commit is not installed)
#   pre-commit not found; see README (Install)
#   (make then reports "Error 1" and exits with code 2)
# VERSION     : v0.1.0   (see CHANGELOG.md)
# DEPTH LEVEL : L2 production-grade
# NOTES       : `lint` runs pre-commit's hooks directly instead of calling
#               shellcheck a second time. One source of truth means the local
#               result and the CI result cannot disagree.
#               Recipe lines MUST start with a TAB, not spaces.
# =============================================================================

.DEFAULT_GOAL := help
.PHONY: help install-hooks lint test scan

help: ## Show targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | sed 's/:.*## /\t/'

install-hooks: ## Install the git pre-commit hook into this clone
	@pre-commit install

lint: ## Run every linter on every tracked file
	@command -v pre-commit >/dev/null || { echo "pre-commit not found; see README (Install)"; exit 1; }
	@pre-commit run --all-files

test: ## Run tests (bats) if a tests/ folder exists
	@if [ -d tests ]; then bats tests; else echo "no tests yet"; fi

scan: ## Scan the working tree and history for secrets
	@command -v gitleaks >/dev/null || { echo "gitleaks not found; see README (Install)"; exit 1; }
	@gitleaks detect --source . --no-banner --redact
