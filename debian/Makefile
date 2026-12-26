# Build, test and publish the hako Debian Vagrant boxes. Run from debian/
# (or from the repo root: make debian-build, make debian-test, ...).
#
#   make                            # build, then test (from debian/)    
#   make build                      # boxes into boxes/: libvirt and virtualbox
#   make build PROVIDERS=libvirt    # just one provider
#   make build PROVIDERS=hyperv     # the Hyper-V box (amd64 only)
#   make test                       # vagrant up each box from a local catalog
#   make fixtures-test              # check example Vagrantfiles
#   make publish                    # GitHub release + update ../debian-13.json
#
# VERSION defaults to today's date (YYYY.MM.DD). Pass VERSION=... to test or
# publish a box built on another day.
#
# arm64 and amd64, each built natively (never emulated) from Debian's
# "generic" cloud image for that architecture.

OS         := debian
OS_VERSION := 13
NAME       := $(OS)-$(OS_VERSION)
BOX        := hako/$(NAME)
REPO       := darkn3rd/hako
# Completes "built from ..." in the release notes.
IMAGE_SOURCE := the Debian generic cloud image
# Both providers on a Mac; on Linux, virtualbox only when VirtualBox is
# installed (KVM is the usual hypervisor there).
ifeq ($(shell uname -s),Darwin)
PROVIDERS  ?= libvirt virtualbox
else
PROVIDERS  ?= libvirt$(if $(shell command -v VBoxManage 2>/dev/null), virtualbox)
endif
MAX_BOOT   ?= 15

# Each lookup below runs once (see ../ubuntu/Makefile for why).
ifndef ARCH
ARCH := $(if $(filter arm64 aarch64,$(shell uname -m)),arm64,amd64)
endif
ifndef VERSION
VERSION := $(shell date +%Y.%m.%d)
endif
HOST_OS := $(shell uname -s)
# Vagrant on Windows (make test PROVIDERS=hyperv) needs file:///C:/... URLs.
FILE_URL := $(if $(findstring _NT,$(HOST_OS)),file:///$(shell cygpath -m "$(CURDIR)"),file://$(CURDIR))

ifneq ($(filter-out arm64 amd64,$(ARCH)),)
$(error unsupported ARCH $(ARCH); use arm64 or amd64)
endif
ifneq ($(filter-out libvirt virtualbox hyperv,$(PROVIDERS)),)
$(error unknown PROVIDERS $(filter-out libvirt virtualbox hyperv,$(PROVIDERS)); use libvirt, virtualbox and/or hyperv)
endif
ifneq ($(filter hyperv,$(PROVIDERS)),)
ifneq ($(ARCH),amd64)
$(error the hyperv box is amd64 only, and boxes are never emulated: build it on an amd64 host)
endif
endif

# Under Rosetta, an Apple Silicon Mac reports itself as x86_64, so the build
# would pick amd64 and fail, since boxes are never emulated. Stop early.
ifeq ($(shell sysctl -n sysctl.proc_translated 2>/dev/null),1)
$(error make is running under Rosetta (x86_64) on Apple Silicon; run it from a native arm64 shell, for example: arch -arm64 make $(MAKECMDGOALS))
endif

QEMU_BINARY := $(if $(filter arm64,$(ARCH)),qemu-system-aarch64,qemu-system-x86_64)

# QEMU accelerator, and the Vagrant provider that boots the libvirt box in
# make test: hvf + vagrant-qemu on a Mac, kvm + vagrant-libvirt on Linux.
ifeq ($(HOST_OS),Darwin)
ACCEL           ?= hvf
LIBVIRT_VAGRANT ?= qemu
else
ACCEL           ?= kvm
LIBVIRT_VAGRANT ?= libvirt
endif

# UEFI firmware. Homebrew's QEMU ships edk2-*.fd in QEMU_SHARE; Linux distros
# package it separately, so on Linux pick the first pair found for the
# architecture: Debian/Ubuntu, Arch, Fedora. Override with EFI_CODE= EFI_VARS=
ifeq ($(HOST_OS),Darwin)
ifndef QEMU_SHARE
QEMU_SHARE := $(shell brew --prefix 2>/dev/null || echo /opt/homebrew)/share/qemu
endif
else
QEMU_SHARE ?= /usr/share/qemu
ifeq ($(ARCH),arm64)
efi_pairs := /usr/share/AAVMF/AAVMF_CODE.fd:/usr/share/AAVMF/AAVMF_VARS.fd \
             /usr/share/edk2/aarch64/QEMU_CODE.fd:/usr/share/edk2/aarch64/QEMU_VARS.fd \
             /usr/share/edk2/aarch64/QEMU_EFI-pflash.raw:/usr/share/edk2/aarch64/vars-template-pflash.raw
else
efi_pairs := /usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd \
             /usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd \
             /usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd
endif
efi_pair  := $(firstword $(foreach p,$(efi_pairs),$(if $(wildcard $(subst :, ,$(p))),$(p))))
EFI_CODE  ?= $(word 1,$(subst :, ,$(efi_pair)))
EFI_VARS  ?= $(word 2,$(subst :, ,$(efi_pair)))
endif

# The newest dated image and its checksum are looked up at build time
# (scripts/cloud-image.sh). Set both to pin one.
CLOUD_IMAGE_URL      ?=
CLOUD_IMAGE_CHECKSUM ?=

CATALOG       := ../$(NAME).json
LOCAL_CATALOG := boxes/$(NAME).local.json
TAG           := $(NAME)-v$(VERSION)
RELEASE_URL   := https://github.com/$(REPO)/releases/download/$(TAG)
box_file       = boxes/$(NAME)-$(VERSION)-$(1)-$(ARCH).box
LIBVIRT_IMAGE := output-libvirt/hako-$(NAME)-$(ARCH).qcow2
HYPERV_IMAGE  := output-hyperv/hako-$(NAME)-$(ARCH)-hyperv.qcow2
# GitHub release assets must be under 2 GiB.
MAX_ASSET     := 2147483648

PACKER_VARS := -var box_version=$(VERSION) -var os_version=$(OS_VERSION) -var arch=$(ARCH) \
               -var accelerator=$(ACCEL) -var qemu_share_dir=$(QEMU_SHARE) \
               $(if $(EFI_CODE),-var efi_code=$(EFI_CODE)) $(if $(EFI_VARS),-var efi_vars=$(EFI_VARS))

.PHONY: all preflight init build build-libvirt build-virtualbox build-hyperv test local-catalog catalog check-size publish clean
.PHONY: fixtures fixtures-test fixtures-list fixtures-env

all: build test

# Fail early, naming every missing tool, instead of minutes into a build.
# Packer needs an ISO tool for the cloud-init seed CD.
preflight:
	@missing=; \
	for c in packer $(QEMU_BINARY) qemu-img jq curl; do \
	  command -v $$c >/dev/null || missing="$$missing $$c"; done; \
	command -v xorriso >/dev/null || command -v mkisofs >/dev/null || \
	  command -v hdiutil >/dev/null || missing="$$missing xorriso"; \
	case " $(PROVIDERS) " in *" virtualbox "*) \
	  command -v VBoxManage >/dev/null || missing="$$missing VBoxManage";; esac; \
	if [ -n "$$missing" ]; then echo "missing:$$missing" >&2; exit 1; fi
	@if [ "$(HOST_OS)" != Darwin ]; then \
	  [ -n "$(EFI_CODE)" ] && [ -f "$(EFI_CODE)" ] && [ -f "$(EFI_VARS)" ] || \
	    { echo "no UEFI firmware found for $(ARCH); install ovmf/qemu-efi-aarch64 (Debian/Ubuntu), edk2-ovmf/edk2-aarch64 (Arch/Fedora) or pass EFI_CODE= EFI_VARS=" >&2; exit 1; }; \
	  [ -r /dev/kvm ] && [ -w /dev/kvm ] || { echo "no access to /dev/kvm (add yourself to the kvm group)" >&2; exit 1; }; \
	fi

init: preflight
	cd packer && packer init .

build: init $(addprefix build-,$(PROVIDERS))

build-libvirt:
	@if [ -n "$(CLOUD_IMAGE_URL)" ]; then set -- "$(CLOUD_IMAGE_URL)" "$(CLOUD_IMAGE_CHECKSUM)"; \
	else set -- $$(scripts/cloud-image.sh $(OS_VERSION) $(ARCH)) || exit 1; fi; \
	echo "cloud image: $$1"; \
	cd packer && packer build -force -only=hako.qemu.libvirt $(PACKER_VARS) \
	  -var cloud_image_url="$$1" -var cloud_image_checksum="$$2" .

# Reuses the finished libvirt image: convert it to a VMDK in a VirtualBox
# OVF, then let Packer add the Guest Additions. (The cloud image variables
# are required by the template but unused by this source.)
build-virtualbox: $(LIBVIRT_IMAGE)
	scripts/make-vbox-ovf.sh $(LIBVIRT_IMAGE) output-vbox-import $(ARCH)
	cd packer && packer build -force -only=hako.virtualbox-ovf.virtualbox $(PACKER_VARS) \
	  -var cloud_image_url=unused -var cloud_image_checksum=none .

# Hyper-V (amd64): boot a copy of the finished libvirt image under QEMU, add
# the guest daemons and boot drivers, and package it with a VHDX. Built on
# the same hosts as the libvirt box; make test PROVIDERS=hyperv needs Windows.
# The libvirt box of this VERSION must exist, so that an old image is not
# packaged under a new date.
build-hyperv: $(LIBVIRT_IMAGE)
	@[ -f $(call box_file,libvirt) ] || { \
	  echo "the hyperv box is made from the libvirt image of the same VERSION, and there is no $(call box_file,libvirt): run make build-libvirt VERSION=$(VERSION) first, or pass the VERSION of the libvirt box you have" >&2; exit 1; }
	cd packer && packer build -force -only=hako-hyperv.qemu.hyperv $(PACKER_VARS) \
	  -var cloud_image_url=unused -var cloud_image_checksum=none \
	  -var base_image=$(LIBVIRT_IMAGE) \
	  -var base_checksum=sha256:$$(shasum -a 256 ../$(LIBVIRT_IMAGE) | cut -d' ' -f1) .
	../scripts/make-hyperv-box.sh $(HYPERV_IMAGE) $(ARCH) vagrantfiles/box.rb $(call box_file,hyperv) hako-$(NAME)

$(LIBVIRT_IMAGE):
	$(MAKE) build-libvirt

# Local catalog with file:// URLs to the boxes in boxes/ (not committed).
local-catalog:
	rm -f $(LOCAL_CATALOG)
	@$(foreach p,$(PROVIDERS),../scripts/catalog.sh $(LOCAL_CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) $(FILE_URL)/$(call box_file,$(p)) &&) true

test: local-catalog
	@$(foreach p,$(PROVIDERS),MAX_BOOT=$(MAX_BOOT) \
	  LIBVIRT_VAGRANT=$(LIBVIRT_VAGRANT) scripts/test-box.sh $(p) \
	  $(FILE_URL)/$(LOCAL_CATALOG) $(VERSION) &&) true

FIXTURES ?=

fixtures: local-catalog
	bash scripts/fixtures gen $(FIXTURES)

fixtures-test: local-catalog
	bash scripts/fixtures test $(FIXTURES)

fixtures-list:
	@bash scripts/fixtures list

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
# (stat -f is BSD/macOS, stat -c is GNU/Linux.)
check-size:
	@for f in $(foreach p,$(PROVIDERS),$(call box_file,$(p))); do \
	  size=$$(stat -f %z "$$f" 2>/dev/null || stat -c %s "$$f") || exit 1; \
	  if [ "$$size" -ge $(MAX_ASSET) ]; then echo "$$f is $$size bytes, over GitHub's 2 GiB limit" >&2; exit 1; fi; \
	  echo "$$f: $$size bytes (limit $(MAX_ASSET))"; \
	done

# Upload the boxes to the GitHub release $(TAG) (created if needed), then
# update $(CATALOG), so a failed or interrupted upload leaves the catalog
# untouched. Commit and push the catalog afterwards.
publish: check-size
	@git fetch -q origin main
	@if [ -n "$$(git rev-list HEAD..origin/main -- $(CATALOG))" ]; then \
	  echo "origin/main has $(CATALOG) changes this checkout lacks; pull first." >&2; exit 1; \
	fi
	gh release view $(TAG) --repo $(REPO) >/dev/null 2>&1 || \
	  gh release create $(TAG) --repo $(REPO) --title "$(BOX) $(VERSION)" --notes ""
	gh release upload $(TAG) --repo $(REPO) --clobber $(foreach p,$(PROVIDERS),$(call box_file,$(p)))
	$(MAKE) catalog VERSION=$(VERSION) PROVIDERS="$(PROVIDERS)"
	../scripts/release-notes.sh $(REPO) $(TAG) $(BOX) $(VERSION) "$(IMAGE_SOURCE)" | \
	  gh release edit $(TAG) --repo $(REPO) --notes-file -
	@echo "Now commit and push $(CATALOG)."

clean:
	rm -rf output-libvirt output-virtualbox output-vbox-import output-hyperv boxes
	rm -f packer-*.log build-*.out
