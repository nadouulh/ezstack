# ezstack — dev environment helpers.
# Every target uses the project kubeconfig (.kube/dev.yaml), never ~/.kube/config.

CLUSTER    ?= ezstack
AGENTS     ?= 2
# Pinned k3s: KubeVirt 1.10 targets Kubernetes 1.36 (k3d's default k3s is too old)
K3S_IMAGE  ?= rancher/k3s:v1.36.7-k3s1
TAG        ?= dev
API_IMAGE  ?= ezstack/api:$(TAG)
FRONT_IMAGE?= ezstack/front:$(TAG)

KUBECONFIG_FILE := $(CURDIR)/.kube/dev.yaml
export KUBECONFIG := $(KUBECONFIG_FILE)

PNPM := corepack pnpm

# Shell tooling, run from pinned images (same commands locally and in CI)
SHELLCHECK := docker run --rm -v $(CURDIR):/mnt -w /mnt koalaman/shellcheck:v0.12.0
SHFMT      := docker run --rm -u $(shell id -u):$(shell id -g) -v $(CURDIR):/mnt -w /mnt mvdan/shfmt:v3.15.0 -i 2

.DEFAULT_GOAL := help
.PHONY: help cluster-up cluster-down cluster-reset kubeconfig status \
        dev-api dev-front images images-import test lint fmt-api check-api \
        fmt-front check-front install fmt-install check-install

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
	  awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-15s\033[0m %s\n", $$1, $$2}'

# ---------------------------------------------------------------- cluster

cluster-up: ## Create the bare k3d dev cluster (no-op if it exists)
	@if k3d cluster list $(CLUSTER) >/dev/null 2>&1; then \
	  echo "Cluster '$(CLUSTER)' already exists"; \
	else \
	  k3d cluster create $(CLUSTER) \
	    --agents $(AGENTS) \
	    --image $(K3S_IMAGE) \
	    --k3s-arg "--disable=traefik@server:*" \
	    --k3s-arg "--disable=servicelb@server:*" \
	    --k3s-arg "--disable=local-storage@server:*" \
	    --kubeconfig-update-default=false \
	    --kubeconfig-switch-context=false \
	    --wait; \
	fi
	@$(MAKE) --no-print-directory kubeconfig

kubeconfig: ## Write the cluster kubeconfig to .kube/dev.yaml
	@mkdir -p $(dir $(KUBECONFIG_FILE))
	@k3d kubeconfig get $(CLUSTER) > $(KUBECONFIG_FILE)
	@chmod 600 $(KUBECONFIG_FILE)
	@echo "Kubeconfig written to $(KUBECONFIG_FILE)"

cluster-down: ## Delete the k3d dev cluster
	k3d cluster delete $(CLUSTER)
	@rm -f $(KUBECONFIG_FILE)

cluster-reset: cluster-down cluster-up ## Recreate a fresh bare cluster

install: ## Install ezstack on the dev cluster (safe to re-run)
	./deploy/install.sh

fmt-install: ## Format the install scripts (shfmt, 2-space indent)
	$(SHFMT) -w deploy

check-install: ## Run the install CI checks locally: ShellCheck, shfmt
	$(SHELLCHECK) $(wildcard deploy/*.sh)
	$(SHFMT) -d deploy

status: ## Show nodes and pods of the dev cluster
	@kubectl get nodes -o wide
	@echo
	@kubectl get pods -A

# ---------------------------------------------------------------- dev loop

dev-api: ## Run the API with live reload (Quarkus dev mode, port 8080)
	cd api && mvn quarkus:dev

dev-front: ## Run the console with Vite (port 5173, /api proxied to 8080)
	cd front && $(PNPM) install && $(PNPM) dev

test: ## Run API tests
	cd api && mvn test

fmt-api: ## Format the API code (google-java-format, AOSP style)
	cd api && mvn -q spotless:apply

check-api: ## Run the API CI checks locally: format, lint, tests, Dockerfile
	cd api && mvn verify
	docker run --rm -i hadolint/hadolint < api/Dockerfile

lint: ## Lint the console
	cd front && $(PNPM) lint

fmt-front: ## Format the console code (Prettier)
	cd front && $(PNPM) format

check-front: ## Run the console CI checks locally: format, lint, typecheck, Dockerfile
	cd front && $(PNPM) install --frozen-lockfile && $(PNPM) format:check && \
	  $(PNPM) lint && $(PNPM) typecheck
	docker run --rm -i hadolint/hadolint < front/Dockerfile

# ---------------------------------------------------------------- images

images: ## Build API and console container images
	docker build -t $(API_IMAGE) api
	docker build -t $(FRONT_IMAGE) front

images-import: images ## Build images and load them into the k3d cluster
	k3d image import $(API_IMAGE) $(FRONT_IMAGE) -c $(CLUSTER)
