ARCH := $(shell uname -m)
REGISTRY := ghcr.io
REPO := gherlein
IMAGE_DEV := $(REGISTRY)/$(REPO)/localdev
IMAGE_FULL := $(REGISTRY)/$(REPO)/localfull
TAG := latest
# Override with VERSION=v1.2.3 for semantic versioning
VERSION ?= $(TAG)

# x86
ifeq ($(ARCH),x86_64)
   TARGETARCH := amd64
endif

# Rockchip/embedded
ifeq ($(ARCH),aarch64)
   TARGETARCH := arm64
endif

# MacOS
ifeq ($(ARCH),arm64)
   TARGETARCH := arm64
endif

.PHONY: help all default full build build-full no-cache no-cache-default no-cache-full
.PHONY: publish publish-preflight publish-local publish-only publish-full publish-full-local publish-all pull pull-full run run-full install install-scripts pre login test

help:
	@echo "Available targets:"
	@echo ""
	@echo "Build targets:"
	@echo "  build          - Build localdev container (lightweight, no Java)"
	@echo "  build-full     - Build localfull container (Java, all Node versions, Atlassian CLI)"
	@echo "  all            - Build both containers (localdev + localfull)"
	@echo "  default        - Alias for 'build' (backwards compatibility)"
	@echo "  full           - Alias for 'build-full' (backwards compatibility)"
	@echo "  no-cache       - Rebuild both containers without cache"
	@echo "  no-cache-default - Rebuild default container without cache"
	@echo "  no-cache-full  - Rebuild full container without cache"
	@echo ""
	@echo "Publish targets:"
	@echo "  publish        - Trigger the GitHub Actions build of both ':latest' images and watch it"
	@echo "  publish-full   - Same run as 'publish' (one run publishes both images)"
	@echo "  publish-all    - Same run as 'publish' (one run publishes both images)"
	@echo "  publish-local  - Push single-arch localdev build (requires VERSION != latest)"
	@echo "  publish-only   - Push existing single-arch localdev image (requires VERSION != latest)"
	@echo "  publish-full-local - Push current platform localfull build (requires VERSION != latest)"
	@echo ""
	@echo "Note: ':latest' is published by GitHub Actions only (multi-arch for localdev,"
	@echo "      amd64 for localfull). 'publish' builds from origin/main, so it requires a"
	@echo "      clean tree pushed to main. For a local image, just 'make build'/'make build-full'."
	@echo ""
	@echo "Pull targets:"
	@echo "  pull           - Pull localdev from $(IMAGE_DEV):$(VERSION)"
	@echo "  pull-full      - Pull localfull from $(IMAGE_FULL):$(VERSION)"
	@echo ""
	@echo "Run targets:"
	@echo "  run            - Run default container (localdev)"
	@echo "  run-full       - Run full container (localfull)"
	@echo ""
	@echo "Test targets:"
	@echo "  test           - Run launcher mount-collection tests (no podman needed)"
	@echo ""
	@echo "Install targets:"
	@echo "  install        - Install launchers from local files (requires repo clone)"
	@echo "  install-scripts - Extract launchers from container image (no clone needed)"
	@echo "  pre            - Install podman (apt)"
	@echo "  login          - Log in to $(REGISTRY) (required before pushing)"
	@echo ""
	@echo "Variables:"
	@echo "  VERSION        - Image tag (default: latest). Example: make build VERSION=v1.0.0"
	@echo "                   Build targets tag latest locally; publish-* targets refuse to push ':latest'"
	@echo "                   (':latest' is published by GitHub Actions only)"

test:
	bash tests/test-mounts.sh

all: build build-full

build:
	podman build -t $(IMAGE_DEV):$(VERSION) --format docker --memory=16g --build-arg TARGETARCH=${TARGETARCH} --pull .
	@if [ "$(VERSION)" != "latest" ]; then \
		podman tag $(IMAGE_DEV):$(VERSION) $(IMAGE_DEV):latest; \
		echo "Built $(IMAGE_DEV):$(VERSION) and tagged as latest"; \
	else \
		echo "Built $(IMAGE_DEV):$(VERSION)"; \
	fi

build-full:
	podman build -t $(IMAGE_FULL):$(VERSION) --format docker --memory=16g --build-arg TARGETARCH=${TARGETARCH} --pull -f Containerfile.full .
	@if [ "$(VERSION)" != "latest" ]; then \
		podman tag $(IMAGE_FULL):$(VERSION) $(IMAGE_FULL):latest; \
		echo "Built $(IMAGE_FULL):$(VERSION) and tagged as latest"; \
	else \
		echo "Built $(IMAGE_FULL):$(VERSION)"; \
	fi

default: build

full: build-full

no-cache: no-cache-default no-cache-full

no-cache-default:
	podman build -t $(IMAGE_DEV):$(VERSION) --format docker --no-cache --memory=16g --build-arg TARGETARCH=${TARGETARCH} --pull .
	@if [ "$(VERSION)" != "latest" ]; then \
		podman tag $(IMAGE_DEV):$(VERSION) $(IMAGE_DEV):latest; \
		echo "Built $(IMAGE_DEV):$(VERSION) and tagged as latest"; \
	else \
		echo "Built $(IMAGE_DEV):$(VERSION)"; \
	fi

no-cache-full:
	podman build -t $(IMAGE_FULL):$(VERSION) --format docker --no-cache --memory=16g --build-arg TARGETARCH=${TARGETARCH} --pull -f Containerfile.full .
	@if [ "$(VERSION)" != "latest" ]; then \
		podman tag $(IMAGE_FULL):$(VERSION) $(IMAGE_FULL):latest; \
		echo "Built $(IMAGE_FULL):$(VERSION) and tagged as latest"; \
	else \
		echo "Built $(IMAGE_FULL):$(VERSION)"; \
	fi

# These local push targets are SINGLE-ARCH (current platform only). Pushing them
# to :latest would overwrite the multi-arch manifest list that GitHub Actions
# publishes, breaking arm64 pulls. Refuse :latest and require an explicit VERSION.
publish-local: build
	@if [ "$(VERSION)" = "latest" ]; then \
		echo "ERROR: refusing to push a single-arch ':latest' -- it would clobber the multi-arch manifest."; \
		echo "Publish ':latest' via GitHub Actions (.github/workflows/publish-multiarch.yml)."; \
		echo "For a single-arch push, pass a distinct tag: make publish-local VERSION=v1.0.0-amd64"; \
		exit 1; \
	fi
	@echo "Publishing current platform $(IMAGE_DEV):$(VERSION)..."
	podman push "$(IMAGE_DEV):$(VERSION)"
	@echo "Published $(IMAGE_DEV):$(VERSION) (single-arch, current platform)"

publish-only:
	@if [ "$(VERSION)" = "latest" ]; then \
		echo "ERROR: refusing to push a single-arch ':latest' -- it would clobber the multi-arch manifest."; \
		echo "Publish ':latest' via GitHub Actions (.github/workflows/publish-multiarch.yml)."; \
		echo "For a single-arch push, pass a distinct tag: make publish-only VERSION=v1.0.0-amd64"; \
		exit 1; \
	fi
	@if ! podman image exists "$(IMAGE_DEV):$(VERSION)"; then \
		echo "Error: $(IMAGE_DEV):$(VERSION) not found locally. Run 'make build' first."; \
		exit 1; \
	fi
	@echo "Pushing existing $(IMAGE_DEV):$(VERSION) (no rebuild)..."
	podman push "$(IMAGE_DEV):$(VERSION)"
	@echo "Pushed $(IMAGE_DEV):$(VERSION) (single-arch, current platform)"

GH_WORKFLOW := publish-multiarch.yml

# 'gh workflow run' builds from origin/main, NOT the working tree. Publishing with
# uncommitted or unpushed changes would ship an image that silently does not match
# your checkout, so require the two to agree instead of warning after the fact.
publish-preflight:
	@command -v gh >/dev/null 2>&1 || { echo "ERROR: 'gh' not found -- install the GitHub CLI to publish."; exit 1; }
	@gh auth status >/dev/null 2>&1 || { echo "ERROR: 'gh' is not logged in -- run: gh auth login"; exit 1; }
	@if [ "$(VERSION)" != "latest" ]; then \
		echo "ERROR: $(GH_WORKFLOW) only publishes ':latest'; VERSION=$(VERSION) would be silently ignored."; \
		echo "For a tagged single-arch push, use: make publish-local VERSION=$(VERSION)"; \
		exit 1; \
	fi
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "ERROR: working tree is dirty, and CI builds from origin/main -- commit and push first:"; \
		git status --short; \
		exit 1; \
	fi
	@git fetch --quiet origin main
	@if [ "$$(git rev-parse HEAD)" != "$$(git rev-parse origin/main)" ]; then \
		echo "ERROR: HEAD does not match origin/main -- CI would build different code than you have."; \
		echo "Run: git push origin main"; \
		exit 1; \
	fi

# One workflow run publishes both images (it has a build+merge job pair per image),
# so these three targets all trigger the same run rather than pretending to differ.
publish publish-full publish-all: publish-preflight
	@echo "Triggering $(GH_WORKFLOW) on origin/main ($$(git rev-parse --short HEAD))..."
	@echo "Publishes $(IMAGE_DEV):latest (multi-arch) and $(IMAGE_FULL):latest (amd64)."
	gh workflow run $(GH_WORKFLOW)
	@echo "Waiting for the run to register..."
	@sleep 6
	@gh run watch "$$(gh run list --workflow=$(GH_WORKFLOW) --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status

publish-multiarch-manual: build
	@echo "Building multi-arch manifest for $(IMAGE_DEV):$(VERSION)..."
	@echo "Building amd64 image..."
	podman build --platform=linux/amd64 -t "$(IMAGE_DEV):$(VERSION)-amd64" --format docker --memory=16g --build-arg TARGETARCH=amd64 --pull .
	@echo "Building arm64 image..."
	podman build --platform=linux/arm64 -t "$(IMAGE_DEV):$(VERSION)-arm64" --format docker --memory=16g --build-arg TARGETARCH=arm64 --pull .
	@echo "Pushing architecture-specific images..."
	podman push "$(IMAGE_DEV):$(VERSION)-amd64"
	podman push "$(IMAGE_DEV):$(VERSION)-arm64"
	@echo "Creating multi-arch manifest..."
	podman manifest rm "$(IMAGE_DEV):$(VERSION)" 2>/dev/null || true
	podman manifest create "$(IMAGE_DEV):$(VERSION)"
	podman manifest add "$(IMAGE_DEV):$(VERSION)" "$(IMAGE_DEV):$(VERSION)-amd64"
	podman manifest add "$(IMAGE_DEV):$(VERSION)" "$(IMAGE_DEV):$(VERSION)-arm64"
	podman manifest push "$(IMAGE_DEV):$(VERSION)"
	@if [ "$(VERSION)" != "latest" ]; then \
		echo "Creating multi-arch manifest for latest..."; \
		podman manifest rm "$(IMAGE_DEV):latest" 2>/dev/null || true; \
		podman manifest create "$(IMAGE_DEV):latest"; \
		podman manifest add "$(IMAGE_DEV):latest" "$(IMAGE_DEV):$(VERSION)-amd64"; \
		podman manifest add "$(IMAGE_DEV):latest" "$(IMAGE_DEV):$(VERSION)-arm64"; \
		podman manifest push "$(IMAGE_DEV):latest"; \
		echo "Published $(IMAGE_DEV):$(VERSION) and $(IMAGE_DEV):latest (multi-arch)"; \
	else \
		echo "Published $(IMAGE_DEV):$(VERSION) (multi-arch)"; \
	fi

publish-full-local: build-full
	@if [ "$(VERSION)" = "latest" ]; then \
		echo "ERROR: refusing to push a single-arch ':latest' -- it would clobber the multi-arch manifest."; \
		echo "Publish ':latest' via GitHub Actions (.github/workflows/publish-multiarch.yml)."; \
		echo "For a single-arch push, pass a distinct tag: make publish-full-local VERSION=v1.0.0-amd64"; \
		exit 1; \
	fi
	@echo "Publishing current platform $(IMAGE_FULL):$(VERSION)..."
	podman push "$(IMAGE_FULL):$(VERSION)"
	@echo "Published $(IMAGE_FULL):$(VERSION) (single-arch, current platform)"

# localfull is amd64-only (never used on arm64/RPi), so there is no multi-arch
# manifest to build here -- this just builds and pushes the amd64 image.
publish-full-multiarch-manual: build-full
	@echo "Building amd64 $(IMAGE_FULL):$(VERSION)..."
	podman build --platform=linux/amd64 -t "$(IMAGE_FULL):$(VERSION)" --format docker --memory=16g --build-arg TARGETARCH=amd64 --pull -f Containerfile.full .
	podman push "$(IMAGE_FULL):$(VERSION)"
	@if [ "$(VERSION)" != "latest" ]; then \
		podman tag "$(IMAGE_FULL):$(VERSION)" "$(IMAGE_FULL):latest"; \
		podman push "$(IMAGE_FULL):latest"; \
		echo "Published $(IMAGE_FULL):$(VERSION) and $(IMAGE_FULL):latest (amd64)"; \
	else \
		echo "Published $(IMAGE_FULL):$(VERSION) (amd64)"; \
	fi

pull:
	@echo "Pulling $(IMAGE_DEV):$(VERSION)..."
	podman pull $(IMAGE_DEV):$(VERSION)
	@echo "Pulled $(IMAGE_DEV):$(VERSION)"

pull-full:
	@echo "Pulling $(IMAGE_FULL):$(VERSION)..."
	podman pull $(IMAGE_FULL):$(VERSION)
	@echo "Pulled $(IMAGE_FULL):$(VERSION)"

run:
	podman run --rm -it -v "$(shell pwd):/workspace" $(IMAGE_DEV):$(VERSION) bash

run-full:
	podman run --rm -it -v "$(shell pwd):/workspace" $(IMAGE_FULL):$(VERSION) bash

login:
	echo "$$GH_TOKEN" | podman login $(REGISTRY) -u $(REPO) --password-stdin

pre:
	sudo apt-get -y install podman

install:
	@if podman image exists $(IMAGE_DEV):latest 2>/dev/null; then \
		cp localdev ~/bin && chmod +x ~/bin/localdev && echo "Installed localdev to ~/bin"; \
		cp localdevnet ~/bin && chmod +x ~/bin/localdevnet && echo "Installed localdevnet to ~/bin"; \
	else \
		echo "Warning: $(IMAGE_DEV):latest image not found, skipping localdev/localdevnet install (run 'make build' or 'make pull' first)"; \
	fi
	@if podman image exists $(IMAGE_FULL):latest 2>/dev/null; then \
		cp localfull ~/bin && chmod +x ~/bin/localfull && echo "Installed localfull to ~/bin"; \
	else \
		echo "Warning: $(IMAGE_FULL):latest image not found, skipping localfull install (run 'make build-full' or 'make pull-full' first)"; \
	fi
	@cp localdevpull ~/bin && chmod +x ~/bin/localdevpull && echo "Installed localdevpull to ~/bin"
	@cp localdev-mounts.sh ~/bin && echo "Installed localdev-mounts.sh to ~/bin"
	@cp localdev-mounts.toml.example ~/bin && echo "Installed localdev-mounts.toml.example to ~/bin"
	@echo ""
	@echo "To update to the latest container images, run: localdevpull"

install-scripts:
	@echo "Extracting launcher scripts from container..."
	@mkdir -p ~/bin
	@podman run --rm -v ~/bin:/output $(IMAGE_DEV):latest sh -c 'cp /opt/localdev/bin/* /output/ && chmod +x /output/*' 2>/dev/null || \
		(echo "Error: Could not extract scripts. Pull the image first: make pull" && exit 1)
	@echo 'Creating localdevpull script...'
	@echo '#!/bin/bash' > ~/bin/localdevpull
	@echo '# Pull the latest localdev container image' >> ~/bin/localdevpull
	@echo '' >> ~/bin/localdevpull
	@echo 'REGISTRY=ghcr.io' >> ~/bin/localdevpull
	@echo 'REPO=gherlein' >> ~/bin/localdevpull
	@echo 'IMAGE_DEV=$${REGISTRY}/$${REPO}/localdev' >> ~/bin/localdevpull
	@echo 'TAG=latest' >> ~/bin/localdevpull
	@echo '' >> ~/bin/localdevpull
	@echo 'if command -v podman >/dev/null 2>&1; then' >> ~/bin/localdevpull
	@echo '    RUNTIME=podman' >> ~/bin/localdevpull
	@echo 'elif command -v docker >/dev/null 2>&1; then' >> ~/bin/localdevpull
	@echo '    RUNTIME=docker' >> ~/bin/localdevpull
	@echo 'else' >> ~/bin/localdevpull
	@echo '    echo "Error: Neither podman nor docker found in PATH" >&2' >> ~/bin/localdevpull
	@echo '    exit 1' >> ~/bin/localdevpull
	@echo 'fi' >> ~/bin/localdevpull
	@echo '' >> ~/bin/localdevpull
	@echo 'echo "Pulling $${IMAGE_DEV}:$${TAG} using $${RUNTIME}..."' >> ~/bin/localdevpull
	@echo '$${RUNTIME} pull $${IMAGE_DEV}:$${TAG}' >> ~/bin/localdevpull
	@chmod +x ~/bin/localdevpull
	@echo "Installed launcher scripts to ~/bin/"
	@echo "  - localdev"
	@echo "  - localdevnet"
	@if podman image exists $(IMAGE_FULL):latest 2>/dev/null; then \
		echo "  - localfull"; \
	fi
	@echo "  - localdevpull"
	@echo ""
	@echo "To update to the latest container images, run: localdevpull"
