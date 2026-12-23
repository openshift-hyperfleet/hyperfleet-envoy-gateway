.DEFAULT_GOAL := help

GO ?= go
UPSTREAM_DIR := envoy-gateway
BINARY_PATH ?= bin/envoy-gateway
GOFLAGS ?= -trimpath
# Upstream builds without cgo (envoy-gateway tools/make/golang.mk).
CGO_ENABLED ?= 0
EG_VERSION := $(shell cat $(UPSTREAM_DIR)/VERSION)
APP_VERSION ?= $(patsubst v%,%,$(EG_VERSION))
EG_COMMIT ?= $(shell git -C $(UPSTREAM_DIR) rev-parse HEAD 2>/dev/null || echo unknown)
VERSION_PACKAGE := github.com/envoyproxy/gateway/internal/cmd/version
LDFLAGS := -s -w \
	-X $(VERSION_PACKAGE).envoyGatewayVersion=$(EG_VERSION) \
	-X $(VERSION_PACKAGE).gitCommitID=$(EG_COMMIT)

IMAGE_REGISTRY ?= quay.io/openshift-hyperfleet
IMAGE_NAME ?= hyperfleet-envoy-gateway
IMAGE_TAG ?= $(APP_VERSION)
PLATFORM ?= linux/amd64
CONTAINER_TOOL ?= $(shell command -v podman 2>/dev/null || command -v docker 2>/dev/null)

.PHONY: help
help: ## Display this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nUsage:\n  make \033[36m<target>\033[0m\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } ' $(MAKEFILE_LIST)

##@ Development

.PHONY: build
build: ## Build envoy-gateway from the submodule into bin/, with overlay/fips.go in its main package
	mkdir -p bin
	printf '{"Replace":{"%s":"%s"}}\n' "$(CURDIR)/$(UPSTREAM_DIR)/cmd/envoy-gateway/fips.go" "$(CURDIR)/overlay/fips.go" > bin/overlay.json
	cd $(UPSTREAM_DIR) && CGO_ENABLED=$(CGO_ENABLED) $(GO) build $(GOFLAGS) -overlay "$(CURDIR)/bin/overlay.json" \
		-ldflags "$(LDFLAGS)" -o "$(CURDIR)/$(BINARY_PATH)" ./cmd/envoy-gateway

.PHONY: test
test: ## Run the upstream unit tests of the commands in the image
	cd $(UPSTREAM_DIR) && $(GO) test ./cmd/envoy-gateway/... ./internal/cmd ./internal/cmd/envoy ./internal/cmd/version

.PHONY: lint
lint: ## Run shellcheck
	shellcheck scripts/*.sh

.PHONY: clean
clean: ## Remove build artifacts
	rm -rf bin

##@ Envoy Gateway Version

.PHONY: update-envoy-gateway
update-envoy-gateway: ## Move the submodule and every pin to an upstream release: make update-envoy-gateway VERSION=v1.9.N
	scripts/update-envoy-gateway.sh $(VERSION)

.PHONY: verify-envoy-gateway
verify-envoy-gateway: ## Fail if the committed submodule or a pin is not the upstream release
	@scripts/update-envoy-gateway.sh $(EG_VERSION) > /dev/null
	@git diff --exit-code HEAD -- $(UPSTREAM_DIR) Dockerfile README.md || (echo "envoy-gateway or its pins are out of date; run 'make update-envoy-gateway VERSION=$(EG_VERSION)' and commit the result" && exit 1)

##@ Container Images

.PHONY: check-container-tool
check-container-tool:
ifndef CONTAINER_TOOL
	@echo "Error: No container tool found (podman or docker)"
	@echo ""
	@echo "Please install one of:"
	@echo "  brew install podman   # macOS"
	@echo "  brew install docker   # macOS"
	@echo "  dnf install podman    # Fedora/RHEL"
	@exit 1
endif

.PHONY: image
image: check-container-tool ## Build container image with configurable registry/tag
	@echo "Building image $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG) ..."
	$(CONTAINER_TOOL) build \
		--platform $(PLATFORM) \
		--build-arg APP_VERSION=$(APP_VERSION) \
		--build-arg EG_COMMIT=$(EG_COMMIT) \
		-t $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG) .
	@echo "Image built: $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG)"

.PHONY: image-push
image-push: image ## Build and push container image
	@echo "Pushing image $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG) ..."
	$(CONTAINER_TOOL) push $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG)
	@echo "Image pushed: $(IMAGE_REGISTRY)/$(IMAGE_NAME):$(IMAGE_TAG)"
