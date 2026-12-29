# Build, test and publish the hako Ubuntu Vagrant boxes. Run from ubuntu/
# (or from the repo root: make ubuntu-build, make ubuntu-test, ...).
#
#   make build                      # libvirt + virtualbox boxes into boxes/
#   make build PROVIDERS=libvirt    # just one provider
#   make build PROVIDERS=hyperv     # the Hyper-V box (amd64 only)
#   make test                       # vagrant up each box from a local catalog
#   make fixtures                   # example Vagrantfiles per provider and boot mode
#   make fixtures-test              # boot each one that this machine can run
#   make publish                    # GitHub release + update ../ubuntu-26.04.json
#
# VARIANT=docker works on hako/ubuntu-26.04-docker instead: the finished
# libvirt image with Docker added, published as a vz box (vagrant-vz):
#
#   make build VARIANT=docker       # needs this VERSION's libvirt box built first
#   make test VARIANT=docker        # vz: run from a shell with Local Network access
#   make publish VARIANT=docker     # + update ../ubuntu-26.04-docker.json
#
# VERSION defaults to today's date (YYYY.MM.DD). Pass VERSION=... to test or
# publish a box built on another day.

include ../scripts/require-sh.mk

OS         := ubuntu
OS_VERSION := 26.04
BASE_NAME  := $(OS)-$(OS_VERSION)
REPO       := darkn3rd/hako
# Empty for the base box, or docker (see the top of this file).
VARIANT    ?=
ifeq ($(VARIANT),)
NAME       := $(BASE_NAME)
# Completes "built from ..." in the release notes.
IMAGE_SOURCE := the Ubuntu $(OS_VERSION) cloud image
PROVIDERS  ?= libvirt virtualbox
else ifeq ($(VARIANT),docker)
NAME       := $(BASE_NAME)-docker
IMAGE_SOURCE := the Ubuntu $(OS_VERSION) cloud image, with Docker CE added
PROVIDERS  ?= vz
else
$(error unknown VARIANT=$(VARIANT); use docker or leave it empty)
endif
BOX        := hako/$(NAME)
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

# Vagrant on Windows (make test PROVIDERS=hyperv) needs file:///C:/... URLs.
FILE_URL := $(if $(findstring _NT,$(shell uname -s)),file:///$(shell cygpath -m "$(CURDIR)"),file://$(CURDIR))

ifneq ($(filter hyperv,$(PROVIDERS)),)
ifneq ($(ARCH),amd64)
$(error the hyperv box is amd64 only, and boxes are never emulated: build it on an amd64 host)
endif
endif

# Under Rosetta, an Apple Silicon Mac reports itself as x86_64, so the build
# would pick amd64 and fail, since boxes are never emulated. Stop early instead.
ifeq ($(shell sysctl -n sysctl.proc_translated 2>/dev/null),1)
$(error make is running under Rosetta (x86_64) on Apple Silicon; run it from a native arm64 shell, for example: arch -arm64 make $(MAKECMDGOALS))
endif

# Only the fixtures use these three. The build is macOS only, but a box copied
# into boxes/ can be checked on Linux too, where the UEFI firmware is packaged
# apart from QEMU: pick the first pair found (Debian/Ubuntu, Arch, Fedora).
# On a Mac both stay empty: the firmware is in QEMU_SHARE.
HOST_OS     := $(shell uname -s)
QEMU_BINARY := $(if $(filter arm64,$(ARCH)),qemu-system-aarch64,qemu-system-x86_64)
ifneq ($(HOST_OS),Darwin)
efi_pairs := /usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd \
             /usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd \
             /usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd
efi_pair  := $(firstword $(foreach p,$(efi_pairs),$(if $(wildcard $(subst :, ,$(p))),$(p))))
EFI_CODE  ?= $(word 1,$(subst :, ,$(efi_pair)))
EFI_VARS  ?= $(word 2,$(subst :, ,$(efi_pair)))
endif

# The image's current checksum is looked up at build time
# (scripts/cloud-image.sh). Set both to use another image.
CLOUD_IMAGE_URL      ?=
CLOUD_IMAGE_CHECKSUM ?=

# The catalog lives at the repo root: GitHub Pages serves it from there.
CATALOG       := ../$(NAME).json
LOCAL_CATALOG := boxes/$(NAME).local.json
TAG           := $(NAME)-v$(VERSION)
RELEASE_URL   := https://github.com/$(REPO)/releases/download/$(TAG)
box_file       = boxes/$(NAME)-$(VERSION)-$(1)-$(ARCH).box
LIBVIRT_IMAGE := output-libvirt/hako-$(BASE_NAME)-$(ARCH).qcow2
HYPERV_IMAGE  := output-hyperv/hako-$(BASE_NAME)-$(ARCH)-hyperv.qcow2
DOCKER_IMAGE  := output-docker/hako-$(BASE_NAME)-$(ARCH)-docker.qcow2
# GitHub release assets must be under 2 GiB.
MAX_ASSET     := 2147483648

PACKER_VARS := -var box_version=$(VERSION) -var os_name=$(OS) \
               -var os_version=$(OS_VERSION) -var arch=$(ARCH) \
               -var qemu_share_dir=$(QEMU_SHARE)

.PHONY: all init build build-libvirt build-virtualbox build-hyperv build-vz build-docker-image test local-catalog catalog check-size publish clean

all: build test

init:
	cd packer && packer init .

build: init $(addprefix build-,$(PROVIDERS))

build-libvirt:
	@if [ -n "$(CLOUD_IMAGE_URL)" ]; then set -- "$(CLOUD_IMAGE_URL)" "$(CLOUD_IMAGE_CHECKSUM)"; \
	else set -- $$(scripts/cloud-image.sh $(OS_VERSION) $(ARCH)) || exit 1; fi; \
	echo "cloud image: $$1"; \
	file=$$(../scripts/fetch-source.sh "$$1" "$$2") || exit 1; \
	cd packer && packer build -force -only=hako.qemu.libvirt $(PACKER_VARS) \
	  -var cloud_image_url="$$1" -var cloud_image_checksum="$$2" -var cloud_image_file="$$file" .

# Reuses the finished libvirt image (see README): convert it to a VMDK in a
# VirtualBox OVF, then let Packer add the VirtualBox Guest Additions.
build-virtualbox: $(LIBVIRT_IMAGE)
	scripts/make-vbox-ovf.sh $(LIBVIRT_IMAGE) output-vbox-import $(ARCH)
	cd packer && packer build -force -only=hako.virtualbox-ovf.virtualbox $(PACKER_VARS) .

ifeq ($(VARIANT),)
# Hyper-V (amd64): boot a copy of the finished libvirt image under QEMU, add
# the guest daemons and boot drivers, and package it with a VHDX. Built on
# the same hosts as the libvirt box; make test PROVIDERS=hyperv needs Windows.
# The image must be the one in this VERSION's libvirt box, so that it is not
# packaged under another date.
build-hyperv: $(LIBVIRT_IMAGE)
	@../scripts/check-libvirt-image.sh $(LIBVIRT_IMAGE) $(call box_file,libvirt) $(VERSION)
	cd packer && packer build -force -only=hako-hyperv.qemu.hyperv $(PACKER_VARS) \
	  -var base_image=$(LIBVIRT_IMAGE) \
	  -var base_checksum=sha256:$$(shasum -a 256 ../$(LIBVIRT_IMAGE) | cut -d' ' -f1) .
	../scripts/make-hyperv-box.sh $(HYPERV_IMAGE) $(ARCH) vagrantfiles/box.rb $(call box_file,hyperv) hako-$(NAME)
else
build-hyperv:
	@echo "the hyperv box is only built without VARIANT" >&2; exit 1
endif

$(LIBVIRT_IMAGE):
	$(MAKE) build-libvirt VARIANT=

# The Docker layer starts from this VERSION's finished libvirt image, so the
# docker box is always that base box plus Docker. Packer copies the image
# (output-libvirt is left as is) and runs scripts/docker.sh, then cleanup.sh.
build-docker-image:
	@[ -f $(LIBVIRT_IMAGE) ] && [ -f boxes/$(BASE_NAME)-$(VERSION)-libvirt-$(ARCH).box ] || { \
	  echo "VARIANT=docker builds on hako/$(BASE_NAME) $(VERSION): run make build-libvirt (VERSION=$(VERSION)) first" >&2; exit 1; }
	cd packer && packer build -force -only=hako-docker.qemu.docker $(PACKER_VARS) \
	  -var base_image=$(LIBVIRT_IMAGE) \
	  -var base_checksum=sha256:$$(shasum -a 256 ../$(LIBVIRT_IMAGE) | cut -d' ' -f1) .

# vz box (vagrant-vz): the image as a raw disk. Only VARIANT=docker has one.
ifeq ($(VARIANT),docker)
build-vz: build-docker-image
	../scripts/make-vz-box.sh $(DOCKER_IMAGE) $(ARCH) vagrantfiles/docker.rb $(call box_file,vz)
else
build-vz:
	@echo "vz boxes are only built with VARIANT=docker" >&2; exit 1
endif

# Local catalog with file:// URLs to the boxes in boxes/ (not committed).
local-catalog:
	rm -f $(LOCAL_CATALOG)
	@$(foreach p,$(PROVIDERS),../scripts/catalog.sh $(LOCAL_CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) $(FILE_URL)/$(call box_file,$(p)) &&) true

test: local-catalog
	@$(foreach p,$(PROVIDERS),BOX=$(BOX) VARIANT=$(VARIANT) MAX_BOOT=$(MAX_BOOT) DOCKER_TEST=$(DOCKER_TEST) scripts/test-box.sh $(p) \
	  $(FILE_URL)/$(LOCAL_CATALOG) $(VERSION) &&) true

# Integration tests, separate from make test (which checks the box itself):
# generated example Vagrantfiles in fixtures/<provider>-<mode>/, one per way
# of booting the box (see scripts/fixtures). FIXTURES= picks some by name.
FIXTURES ?=

.PHONY: fixtures fixtures-test fixtures-list fixtures-env

ifeq ($(VARIANT),)
fixtures: local-catalog
	bash scripts/fixtures gen $(FIXTURES)

fixtures-test: local-catalog
	bash scripts/fixtures test $(FIXTURES)

fixtures-list:
	@bash scripts/fixtures list
else
fixtures fixtures-test fixtures-list:
	@echo "the fixtures cover only the box without VARIANT" >&2; exit 1
endif

# The settings scripts/fixtures needs, as shell assignments.
fixtures-env:
	@printf "%s='%s'\n" \
	  ARCH "$(ARCH)" VERSION "$(VERSION)" BOX "$(BOX)" NAME "$(NAME)" HOST_OS "$(HOST_OS)" \
	  QEMU_BINARY "$(QEMU_BINARY)" QEMU_SHARE "$(QEMU_SHARE)" \
	  EFI_CODE "$(EFI_CODE)" EFI_VARS "$(EFI_VARS)" LOCAL_CATALOG "$(LOCAL_CATALOG)" \
	  LIBVIRT_BOX "$(call box_file,libvirt)" VIRTUALBOX_BOX "$(call box_file,virtualbox)" \
	  HYPERV_BOX "$(call box_file,hyperv)" \
	  PROVIDERS "$(strip $(PROVIDERS))"

# Update the committed catalog with the release download URLs + checksums.
catalog:
	@$(foreach p,$(PROVIDERS),../scripts/catalog.sh $(CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) $(RELEASE_URL)/$(notdir $(call box_file,$(p))) &&) true

# Every box must exist and be under GitHub's release asset limit.
check-size:
	@for f in $(foreach p,$(PROVIDERS),$(call box_file,$(p))); do \
	  size=$$(stat -c %s "$$f" 2>/dev/null || stat -f %z "$$f") || exit 1; \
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
	$(MAKE) catalog VERSION=$(VERSION) PROVIDERS="$(PROVIDERS)" VARIANT=$(VARIANT)
	../scripts/release-notes.sh $(REPO) $(TAG) $(BOX) $(VERSION) "$(IMAGE_SOURCE)" | \
	  gh release edit $(TAG) --repo $(REPO) --notes-file -
	@echo "Now commit and push $(CATALOG)."

clean:
	rm -rf output-libvirt output-virtualbox output-vbox-import output-hyperv output-docker boxes
	rm -f packer-*.log build-*.out
	rm -rf fixtures
