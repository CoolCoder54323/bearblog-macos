# Shortcuts for build.sh and check.sh, which do the work. Run `make` to list them.
.DEFAULT_GOAL := help
.PHONY: help run build release dist clean check test lint format fix deadcode

help: ## Show this list
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-10s %s\n", $$1, $$2}'

run: ## Build and open the app
	@./build.sh run

build: ## Debug build
	@./build.sh

release: ## Optimized universal build
	@./build.sh release

dist: ## Package the DMG and zip (make dist VERSION=1.2.0)
	@$(if $(VERSION),VERSION=$(VERSION)) ./build.sh dist

clean: ## Delete build/
	@./build.sh clean

check: ## Run every check, like CI
	@./check.sh

test: ## Tests and coverage
	@./check.sh test

lint: ## SwiftLint (skipped if not installed)
	@./check.sh lint

format: ## Check formatting
	@./check.sh format

fix: ## Reformat the code
	@./check.sh fix

deadcode: ## Find unused code (skipped if not installed)
	@./check.sh deadcode
