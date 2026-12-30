# Build, test and publish the hako Gentoo Vagrant box. Run from gentoo/
# (or from the repo root: make gentoo-build, make gentoo-test, ...).
#
#   make                            # build, then test (from gentoo/)
#   make build                      # boxes into boxes/: libvirt and virtualbox
#   make build PROVIDERS=libvirt    # just one provider
#   make build PROVIDERS=hyperv     # the Hyper-V box (amd64 only; also on Windows)
#   make build PROVIDERS=wsl2       # the WSL2 box (on Linux, or Windows with WSL)
#   make test                       # vagrant up each box from a local catalog
#   make fixtures                   # example Vagrantfiles per provider and boot mode
#   make fixtures-test              # boot each one that this machine can run
#   make publish                    # GitHub release + update ../gentoo.json
#
# Gentoo is a rolling release, so the box has no OS version: the box version
# (today's date, YYYY.MM.DD) is the snapshot. Pass VERSION=... to test or
# publish a box built on another day.
#
# arm64 and amd64, each built natively (never emulated) from Gentoo's weekly
# cloud-init disk image for that architecture. The VirtualBox box is made
# from the finished libvirt image, with the prebuilt dist-kernel and the
# Guest Additions from Portage (see README.md, "VirtualBox").

include ../scripts/require-sh.mk

OS         := gentoo
NAME       := $(OS)
BOX        := hako/$(NAME)
REPO       := darkn3rd/hako
# Completes "built from ..." in the release notes.
IMAGE_SOURCE := the weekly Gentoo cloud-init disk image
WSL2_SOURCE  := the weekly Gentoo stage3 (systemd)
# Both providers on a Mac; on Linux, virtualbox only when VirtualBox is
# installed (KVM is the usual hypervisor there). Windows builds the wsl2 one.
ifeq ($(shell uname -s),Darwin)
PROVIDERS  ?= libvirt virtualbox
else ifneq ($(findstring _NT,$(shell uname -s)),)
PROVIDERS  ?= wsl2
else
PROVIDERS  ?= libvirt$(if $(shell command -v VBoxManage 2>/dev/null), virtualbox)
endif
MAX_BOOT   ?= 15
# 0 skips installing Docker and running containers in make test.
DOCKER_TEST ?= 1

# Each lookup below runs once (see ../ubuntu/Makefile for why).
ifndef ARCH
ARCH := $(if $(filter arm64 aarch64,$(shell uname -m)),arm64,amd64)
endif
ifndef VERSION
VERSION := $(shell date +%Y.%m.%d)
endif
HOST_OS := $(shell uname -s)
# Set in MSYS2, Cygwin and Git Bash, whose uname -s is like MSYS_NT-10.0-26100.
WINDOWS := $(findstring _NT,$(HOST_OS))
# Vagrant on Windows (make test PROVIDERS=hyperv) needs file:///C:/... URLs.
FILE_URL := $(if $(findstring _NT,$(HOST_OS)),file:///$(shell cygpath -m "$(CURDIR)"),file://$(CURDIR))

ifneq ($(filter-out arm64 amd64,$(ARCH)),)
$(error unsupported ARCH $(ARCH); use arm64 or amd64)
endif
ifneq ($(filter-out libvirt virtualbox hyperv wsl2,$(PROVIDERS)),)
$(error unknown PROVIDERS $(filter-out libvirt virtualbox hyperv wsl2,$(PROVIDERS)); use libvirt, virtualbox, hyperv and/or wsl2)
endif
# The providers whose boxes Packer builds in a VM. The wsl2 box is a root
# filesystem without a kernel or disk, and needs neither Packer nor QEMU.
VM_PROVIDERS := $(filter-out wsl2,$(PROVIDERS))
ifneq ($(filter hyperv,$(PROVIDERS)),)
ifneq ($(ARCH),amd64)
$(error the hyperv box is amd64 only, and boxes are never emulated: build it on an amd64 host)
endif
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

# The image file name carries its build timestamp, so the URL and checksum
# are looked up at build time (scripts/cloud-image.sh). Set both to pin one.
CLOUD_IMAGE_URL      ?=
CLOUD_IMAGE_CHECKSUM ?=

# The same for the stage3 tarball of the wsl2 box (scripts/stage3.sh).
STAGE3_URL      ?=
STAGE3_CHECKSUM ?=

CATALOG       := ../$(NAME).json
LOCAL_CATALOG := boxes/$(NAME).local.json
TAG           := $(NAME)-v$(VERSION)
RELEASE_URL   := https://github.com/$(REPO)/releases/download/$(TAG)
box_file       = boxes/$(NAME)-$(VERSION)-$(1)-$(ARCH).box
LIBVIRT_IMAGE := output-libvirt/hako-$(NAME)-$(ARCH).qcow2
HYPERV_IMAGE  := output-hyperv/hako-$(NAME)-$(ARCH)-hyperv.qcow2
# The same when built on Windows: where Packer's hyperv-iso builder leaves it,
# and its size (disk_size in packer/variables.pkr.hcl).
HYPERV_DISK      := output-hyperv/build/Virtual Hard Disks/hako-$(NAME)-$(ARCH)-hyperv.vhdx
HYPERV_DISK_SIZE := 64G
WSL2_IMAGE    := output-wsl2/hako-$(NAME)-$(ARCH).wsl
# GitHub release assets must be under 2 GiB.
MAX_ASSET     := 2147483648

PACKER_VARS := -var box_version=$(VERSION) -var arch=$(ARCH) \
               -var accelerator=$(ACCEL) -var qemu_share_dir=$(QEMU_SHARE) \
               $(if $(EFI_CODE),-var efi_code=$(EFI_CODE)) $(if $(EFI_VARS),-var efi_vars=$(EFI_VARS))

.PHONY: all preflight init build build-libvirt build-virtualbox build-hyperv build-wsl2 test local-catalog catalog check-size publish clean \
        fixtures fixtures-test fixtures-list fixtures-env

all: build test

# On Windows, Packer builds the hyperv box on Hyper-V itself, from a template
# with its own plugin. The other VM boxes need QEMU with HVF or KVM.
WINDOWS_VM := $(and $(WINDOWS),$(VM_PROVIDERS))
ifneq ($(WINDOWS_VM),)
PACKER_DIR := packer/hyperv-iso
# Prints the switch and address of the build VM (HYPERV_SWITCH, HYPERV_ADDRESS).
HYPERV_NETWORK := powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ../scripts/hyperv-network.ps1
# Vagrant keeps its keys in the Windows home. Packer would look in the shell's.
VAGRANT_KEY := $(shell cygpath -am "$${VAGRANT_HOME:-$$USERPROFILE/.vagrant.d}/insecure_private_keys/vagrant.key.ed25519")
else
PACKER_DIR := packer
endif

# Fail early, naming every missing tool, instead of minutes into a build.
# Packer needs an ISO tool for the cloud-init seed CD.
ifneq ($(WINDOWS_VM),)
preflight:
	@case " $(VM_PROVIDERS) " in *" libvirt "*|*" virtualbox "*) \
	  echo "on Windows, only the wsl2 box can be built, and the hyperv box where Windows has Hyper-V (Home doesn't)" >&2; exit 1;; esac
	@missing=; \
	for c in packer qemu-img cygpath shasum jq curl; do \
	  command -v $$c >/dev/null || missing="$$missing $$c"; done; \
	command -v xorriso >/dev/null || command -v mkisofs >/dev/null || missing="$$missing xorriso"; \
	if [ -n "$$missing" ]; then \
	  echo "missing:$$missing (PROVIDERS=hyperv scripts/doctor says how to install them)" >&2; exit 1; fi
	@[ -f "$(VAGRANT_KEY)" ] || { echo "missing $(VAGRANT_KEY) (any vagrant command, such as vagrant box list, creates it)" >&2; exit 1; }
	@$(HYPERV_NETWORK) >/dev/null
else
preflight:
	@missing=; \
	for c in $(if $(VM_PROVIDERS),packer $(QEMU_BINARY) qemu-img) $(if $(filter wsl2,$(PROVIDERS)),shasum) jq curl; do \
	  command -v $$c >/dev/null || missing="$$missing $$c"; done; \
	[ -z "$(VM_PROVIDERS)" ] || command -v xorriso >/dev/null || command -v mkisofs >/dev/null || \
	  command -v hdiutil >/dev/null || missing="$$missing xorriso"; \
	case " $(PROVIDERS) " in *" virtualbox "*) \
	  command -v VBoxManage >/dev/null || missing="$$missing VBoxManage";; esac; \
	if [ -n "$$missing" ]; then echo "missing:$$missing" >&2; exit 1; fi
	@if [ -n "$(VM_PROVIDERS)" ] && [ "$(HOST_OS)" != Darwin ]; then \
	  [ -n "$(EFI_CODE)" ] && [ -f "$(EFI_CODE)" ] && [ -f "$(EFI_VARS)" ] || \
	    { echo "no UEFI firmware found for $(ARCH); install ovmf/qemu-efi-aarch64 (Debian/Ubuntu), edk2-ovmf/edk2-aarch64 (Arch/Fedora) or pass EFI_CODE= EFI_VARS=" >&2; exit 1; }; \
	  [ -r /dev/kvm ] && [ -w /dev/kvm ] || { echo "no access to /dev/kvm (add yourself to the kvm group)" >&2; exit 1; }; \
	fi
	@case " $(PROVIDERS) $(HOST_OS) " in *" wsl2 "*" Darwin "*) \
	  echo "the wsl2 box is built on Linux or Windows" >&2; exit 1;; esac
endif

init: preflight
	$(if $(VM_PROVIDERS),cd $(PACKER_DIR) && packer init .)

build: init $(addprefix build-,$(PROVIDERS))

build-libvirt:
	@if [ -n "$(CLOUD_IMAGE_URL)" ]; then set -- "$(CLOUD_IMAGE_URL)" "$(CLOUD_IMAGE_CHECKSUM)"; \
	else set -- $$(scripts/cloud-image.sh $(ARCH)) || exit 1; fi; \
	echo "cloud image: $$1"; \
	file=$$(../scripts/fetch-source.sh "$$1" "$$2") || exit 1; \
	cd packer && packer build -force -only=hako.qemu.libvirt $(PACKER_VARS) \
	  -var cloud_image_url="$$1" -var cloud_image_checksum="$$2" -var cloud_image_file="$$file" .

# Reuses the finished libvirt image: convert it to a VMDK in a VirtualBox
# OVF, then let Packer add the guest support. (The cloud image variables
# are required by the template but unused by this source.)
build-virtualbox: $(LIBVIRT_IMAGE)
	scripts/make-vbox-ovf.sh $(LIBVIRT_IMAGE) output-vbox-import $(ARCH)
	cd packer && packer build -force -only=hako.virtualbox-ovf.virtualbox $(PACKER_VARS) \
	  -var cloud_image_url=unused -var cloud_image_checksum=none .

ifneq ($(WINDOWS_VM),)
# Hyper-V (amd64) on Windows: boot the cloud image on Hyper-V and run the
# scripts of both the libvirt and the hyperv build in it. No libvirt image is
# made or needed. Everything is written under output-hyperv/.
# Packer converts the seed's paths with cygpath for the ISO tool. In Cygwin that
# tool can be MSYS2's, whose /tmp is another one, so it must find both together.
build-hyperv:
	@if [ -n "$(CLOUD_IMAGE_URL)" ]; then set -- "$(CLOUD_IMAGE_URL)" "$(CLOUD_IMAGE_CHECKSUM)"; \
	else set -- $$(scripts/cloud-image.sh $(ARCH)) || exit 1; fi; \
	echo "cloud image: $$1"; \
	file=$$(../scripts/fetch-source.sh "$$1" "$$2") || exit 1; \
	[ -f "$$file" ] || { echo "pass CLOUD_IMAGE_CHECKSUM=sha256:... with CLOUD_IMAGE_URL" >&2; exit 1; }; \
	case "$$1:$$2" in http://*|https://*|*:none) ;; \
	  *) echo "$$(printf %s "$${2#sha*:}" | tr A-F a-f)  $$file" | shasum -c - >&2 || \
	    { echo "$$file does not match CLOUD_IMAGE_CHECKSUM=$$2" >&2; exit 1; };; esac; \
	../scripts/hyperv-disk.sh "$$file" $(HYPERV_DISK_SIZE) output-hyperv/source.vhdx && \
	$(HYPERV_NETWORK) > output-hyperv/network.pkrvars.json && \
	cat output-hyperv/network.pkrvars.json && \
	iso=$$(command -v xorriso || command -v mkisofs) && \
	cd $(PACKER_DIR) && PATH="$${iso%/*}:$$PATH" packer build -force -var box_version=$(VERSION) -var cloud_image_url="$$1" \
	  -var source_disk=../../output-hyperv/source.vhdx -var vagrant_private_key="$(VAGRANT_KEY)" \
	  -var-file=../../output-hyperv/network.pkrvars.json .
	../scripts/make-hyperv-box.sh "$(HYPERV_DISK)" $(ARCH) vagrantfiles/box.rb $(call box_file,hyperv) hako-$(NAME)
	rm -f output-hyperv/source.vhdx
else
# Hyper-V (amd64): boot a copy of the finished libvirt image under QEMU, add
# the guest daemons and boot drivers, and package it with a VHDX. Built on
# the same hosts as the libvirt box; make test PROVIDERS=hyperv needs Windows.
# The image must be the one in this VERSION's libvirt box, so that it is not
# packaged under another date.
build-hyperv: $(LIBVIRT_IMAGE)
	@../scripts/check-libvirt-image.sh $(LIBVIRT_IMAGE) $(call box_file,libvirt) $(VERSION)
	cd packer && packer build -force -only=hako-hyperv.qemu.hyperv $(PACKER_VARS) \
	  -var cloud_image_url=unused -var cloud_image_checksum=none \
	  -var base_image=$(LIBVIRT_IMAGE) \
	  -var base_checksum=sha256:$$(shasum -a 256 ../$(LIBVIRT_IMAGE) | cut -d' ' -f1) .
	../scripts/make-hyperv-box.sh $(HYPERV_IMAGE) $(ARCH) vagrantfiles/box.rb $(call box_file,hyperv) hako-$(NAME)
endif

# WSL2: set up the latest stage3 in a chroot and pack it (as root, through
# sudo on Linux or a WSL distro on Windows; see ../scripts/wsl2-rootfs.sh).
build-wsl2:
	@if [ -n "$(STAGE3_URL)" ]; then set -- "$(STAGE3_URL)" "$(STAGE3_CHECKSUM)"; \
	  [ -n "$$2" ] || { echo "STAGE3_URL needs STAGE3_CHECKSUM=sha256:..." >&2; exit 1; }; \
	else set -- $$(scripts/stage3.sh $(ARCH)); [ -n "$$2" ] || exit 1; fi; \
	echo "stage3: $$1"; \
	mkdir -p output-wsl2; \
	tarball=output-wsl2/$$(basename "$$1"); \
	sum_ok() { echo "$${2#sha256:}  $$tarball" | shasum -a 256 -c - >/dev/null 2>&1; }; \
	sum_ok "$$@" || curl -fL --retry 3 -o "$$tarball" "$$1" || exit 1; \
	sum_ok "$$@" || { echo "sha256 mismatch: $$tarball" >&2; exit 1; }; \
	HAKO_VERSION=$(VERSION) HAKO_IMAGE="$$1" ../scripts/wsl2-rootfs.sh "$$tarball" \
	  scripts/wsl2.sh $(WSL2_IMAGE) files/wsl2/* files/hako-ssh-hostkeys.service
	../scripts/make-wsl2-box.sh $(WSL2_IMAGE) $(ARCH) vagrantfiles/box.rb $(call box_file,wsl2)

$(LIBVIRT_IMAGE):
	$(MAKE) build-libvirt

# Local catalog with file:// URLs to the boxes in boxes/ (not committed).
local-catalog:
	rm -f $(LOCAL_CATALOG)
	@$(foreach p,$(PROVIDERS),../scripts/catalog.sh $(LOCAL_CATALOG) $(BOX) $(VERSION) $(p) $(ARCH) \
	  $(call box_file,$(p)) $(FILE_URL)/$(call box_file,$(p)) &&) true

test: local-catalog
	@$(if $(filter wsl2,$(PROVIDERS)),MAX_BOOT=$(MAX_BOOT) DOCKER_TEST=$(DOCKER_TEST) \
	  scripts/test-wsl2.sh $(call box_file,wsl2) $(VERSION) $(ARCH) &&) true
	@$(foreach p,$(VM_PROVIDERS),MAX_BOOT=$(MAX_BOOT) DOCKER_TEST=$(DOCKER_TEST) \
	  LIBVIRT_VAGRANT=$(LIBVIRT_VAGRANT) scripts/test-box.sh $(p) \
	  $(FILE_URL)/$(LOCAL_CATALOG) $(VERSION) &&) true

# Integration tests, separate from make test (which checks the box itself):
# generated example Vagrantfiles in fixtures/<provider>-<mode>/, one per way
# a user runs the box. Name some to act on those only, e.g.
#   make fixtures-test FIXTURES="qemu-bios qemu-uefi"
# See scripts/fixtures.
FIXTURES ?=

# Generate the Vagrantfiles this machine can run, and run nothing.
fixtures: local-catalog
	scripts/fixtures gen $(FIXTURES)

# Generate, boot, check, reload, check and destroy each of them.
fixtures-test: local-catalog
	scripts/fixtures test $(FIXTURES)

fixtures-list:
	@scripts/fixtures list

# The settings scripts/fixtures reads (it must not recompute them).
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
# (stat -c is GNU, -f is BSD; GNU has another -f.)
check-size:
	@for f in $(foreach p,$(PROVIDERS),$(call box_file,$(p))); do \
	  size=$$(stat -c %s "$$f" 2>/dev/null || stat -f %z "$$f") || exit 1; \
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
	../scripts/release-notes.sh $(REPO) $(TAG) $(BOX) $(VERSION) "$(IMAGE_SOURCE)" "$(WSL2_SOURCE)" | \
	  gh release edit $(TAG) --repo $(REPO) --notes-file -
	@echo "Now commit and push $(CATALOG)."

clean:
	rm -rf output-libvirt output-virtualbox output-vbox-import output-hyperv output-wsl2 boxes fixtures
	rm -f packer-*.log build-*.out
