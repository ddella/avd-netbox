SHELL := /bin/bash
ESC := $(shell printf '\033')
GREEN := $(ESC)[32m
RED := $(ESC)[31m
NC := $(ESC)[0m
BOLD_BLACK_ON_GREEN  := $(ESC)[1;30;42m
BOLD_BLACK_ON_YELLOW := $(ESC)[1;30;43m
BOLD_BLACK_ON_RED := $(ESC)[1;30;41m

# .PHONY: help
# help: ## Display help message
# 	@grep -E '^[0-9a-zA-Z_-]+\.*[0-9a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'

.PHONY: help
help: ## Display help message
	@grep -E '^[0-9a-zA-Z_%.-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'

# Shortcuts. Run inside the dev container (except lab-up / lab-down, run on the lab host).
.PHONY: help check-env build deploy-check deploy validate inventory export-check lab-up lab-down

# Optional: make deploy-check LIMIT=dc1-leaf1a
LIMIT_ARG := $(if $(LIMIT),--limit $(LIMIT))

check-env:        ## Check that all environment variables are defined
	@test -n "$$NETBOX_API"   || { echo "NETBOX_API not set: source scripts/netbox-env.sh"; exit 1; }
	@test -n "$$NETBOX_TOKEN" || { echo "NETBOX_TOKEN not set: source scripts/netbox-env.sh"; exit 1; }

onboard-cv:   ## Onboard switches in Cloud Vision
	ansible-playbook playbooks/onboard-cv.yml

build: check-env  ## Generate configs + docs (offline)
	ansible-playbook playbooks/build.yml

deploy-check: build  ## Dry run: show config diff, change nothing
	ansible-playbook playbooks/deploy.yml --check --diff $(LIMIT_ARG)

cv-deploy: build     ## Build and push configs to Cloud Vision
	ansible-playbook playbooks/cv-deploy.yml

deploy: build     ## Push configs over eAPI (asks for confirmation)
	@read -r -p "Push intended configs to the switches$(if $(LIMIT), ($(LIMIT)))? [y/N] " ans; [ "$$ans" = y ]
	ansible-playbook playbooks/deploy.yml --diff $(LIMIT_ARG)

validate: check-env  ## ANTA state validation
	ansible-playbook playbooks/validate.yml $(LIMIT_ARG)

inventory: check-env  ## Show the inventory tree
	ansible-inventory --graph

export-check:     ## Phase 2: preview NetBox -> network_services.yml
	python scripts/netbox_export.py --site dc1 --check

lab-up:           ## On the lab host
	sudo containerlab deploy -t clab/topology.clab.yml

lab-down:         ## On the lab host
	sudo containerlab destroy -t clab/topology.clab.yml --cleanup
