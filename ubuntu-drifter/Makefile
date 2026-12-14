# Build, test and publish the hako Ubuntu Vagrant boxes. Run from ubuntu/
# (or from the repo root: make ubuntu-build, make ubuntu-test, ...).
#
#   make build                      # libvirt + virtualbox boxes into boxes/
#   make build PROVIDERS=libvirt    # just one provider
#   make test                       # vagrant up each box from a local catalog
#   make publish                    # GitHub release + update ../ubuntu-26.04.json
#
# VERSION defaults to today's date (YYYY.MM.DD). Pass VERSION=... to test or
# publish a box built on another day.

OS         := ubuntu
OS_VERSION := 26.04
NAME       := $(OS)-drifter-$(OS_VERSION)
BOX        := hako/$(NAME)
REPO       := darkn3rd/hako
PROVIDERS  ?= libvirt vz
MAX_BOOT   ?= 15
# 0 skips installing Docker and running containers in make test.
DOCKER_TEST ?= 1

# Each lookup below runs once: ifndef keeps a value given on the command line
# or in the environment, and := stores the result instead of re-running the
# command every time the variable is used. That also keeps VERSION from
# changing if a build runs past midnight.

# Build natively for the host: arm64 on Apple Silicon, amd64 on Intel.
ifndef ARCH
ARCH := $(if $(filter arm64 aarch64,$(shell uname -m)),arm64,amd64)
endif
ifndef VERSION
VERSION := $(shell date +%Y.%m.%d)
endif
ifndef QEMU_SHARE
QEMU_SHARE := $(shell brew --prefix 2>/dev/null || echo /opt/homebrew)/share/qemu
endif

# Under Rosetta, an Apple Silicon Mac reports itself as x86_64, so the build
# would pick amd64 and fail, since boxes are never emulated. Stop early instead.
ifeq ($(shell sysctl -n sysctl.proc_translated 2>/dev/null),1)
$(error make is running under Rosetta (x86_64) on Apple Silicon; run it from a native arm64 shell, for example: arch -arm64 make $(MAKECMDGOALS))
endif

# The catalog lives at the repo root: GitHub Pages serves it from there.
CATALOG       := ../$(NAME).json
LOCAL_CATALOG := boxes/$(NAME).local.json
TAG           := $(NAME)-v$(VERSION)
RELEASE_URL   := https://github.com/$(REPO)/releases/download/$(TAG)
box_file       = boxes/$(NAME)-$(VERSION)-$(1)-$(ARCH).box
LIBVIRT_IMAGE := output-libvirt/hako-$(NAME)-$(ARCH).qcow2
# GitHub release assets must be under 2 GiB.
MAX_ASSET     := 2147483648

PACKER_VARS := -var box_version=$(VERSION) -var os_name=$(OS) \
               -var os_version=$(OS_VERSION) -var arch=$(ARCH) \
               -var qemu_share_dir=$(QEMU_SHARE)

.PHONY: all init build build-libvirt build-virtualbox build-vz test local-catalog catalog check-size publish clean

all: build test

init:
	cd packer && packer init .

# libvirt first: the vz and virtualbox boxes are made from its image, so
# building them first would package the previous build's image.
build: init $(addprefix build-,$(filter libvirt,$(PROVIDERS)) $(filter-out libvirt,$(PROVIDERS)))

build-libvirt:
	cd packer && packer build -force -only=hako.qemu.libvirt $(PACKER_VARS) .

# Reuses the finished libvirt image (see README): convert it to a VMDK in a
# VirtualBox OVF, then let Packer add the VirtualBox Guest Additions.
build-virtualbox: $(LIBVIRT_IMAGE)
	scripts/make-vbox-ovf.sh $(LIBVIRT_IMAGE) output-vbox-import $(ARCH)
	cd packer && packer build -force -only=hako.virtualbox-ovf.virtualbox $(PACKER_VARS) .

# Native vagrant-vz box: converts the finished libvirt qcow2 image to raw.
build-vz: $(LIBVIRT_IMAGE)
	scripts/make-vz-box.sh $(LIBVIRT_IMAGE) $(ARCH) vagrantfiles/box.rb $(call box_file,vz)

$(LIBVIRT_IMAGE):
	$(MAKE) build-libvirt

# Local catalog with file:// URLs to the boxes in boxes/ (not committed).
local-catalog:
	rm -f $(LOCAL_CATALOG)
	@$(foreach p,$(PROVIDERS),scripts/catalog.sh $(LOCAL_CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) file://$(CURDIR)/$(call box_file,$(p)) &&) true

test: local-catalog
	@$(foreach p,$(PROVIDERS),BOX=$(BOX) MAX_BOOT=$(MAX_BOOT) DOCKER_TEST=$(DOCKER_TEST) scripts/test-box.sh $(p) \
	  file://$(CURDIR)/$(LOCAL_CATALOG) $(VERSION) &&) true

# Update the committed catalog with the release download URLs + checksums.
catalog:
	@$(foreach p,$(PROVIDERS),scripts/catalog.sh $(CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) $(RELEASE_URL)/$(notdir $(call box_file,$(p))) &&) true

# Every box must exist and be under GitHub's release asset limit.
check-size:
	@for f in $(foreach p,$(PROVIDERS),$(call box_file,$(p))); do \
	  size=$$(stat -f %z "$$f") || exit 1; \
	  if [ "$$size" -ge $(MAX_ASSET) ]; then echo "$$f is $$size bytes, over GitHub's 2 GiB limit" >&2; exit 1; fi; \
	  echo "$$f: $$size bytes (limit $(MAX_ASSET))"; \
	done

# Upload the boxes to the GitHub release $(TAG) (created if needed), then
# update $(CATALOG), so a failed or interrupted upload leaves the catalog
# untouched. Commit and push the catalog afterwards.
#
# Each architecture is published from its own Mac, into the same release and
# catalog version. So publish first checks that origin/main has no catalog
# changes missing here (otherwise the other Mac's entries would be dropped),
# and rewrites the release notes from every box in the release after uploading.
publish: check-size
	@git fetch -q origin main
	@if [ -n "$$(git rev-list HEAD..origin/main -- $(CATALOG))" ]; then \
	  echo "origin/main has $(CATALOG) changes this checkout lacks; pull first." >&2; exit 1; \
	fi
	gh release view $(TAG) --repo $(REPO) >/dev/null 2>&1 || \
	  gh release create $(TAG) --repo $(REPO) --title "$(BOX) $(VERSION)" --notes ""
	gh release upload $(TAG) --repo $(REPO) --clobber $(foreach p,$(PROVIDERS),$(call box_file,$(p)))
	$(MAKE) catalog VERSION=$(VERSION) PROVIDERS="$(PROVIDERS)"
	scripts/release-notes.sh $(REPO) $(TAG) $(BOX) $(OS_VERSION) $(VERSION) | \
	  gh release edit $(TAG) --repo $(REPO) --notes-file -
	@echo "Now commit and push $(CATALOG)."

clean:
	rm -rf output-libvirt output-virtualbox output-vbox-import boxes
	rm -f packer-*.log build-*.out
