# Each distro builds from its own directory (ubuntu/, archlinux/, gentoo/,
# rockylinux/, almalinux/, debian/, fedora/, alpine/, freebsd/, nixos/, endeavouros/). These targets forward to them, e.g.:
#
#   make ubuntu-build PROVIDERS=libvirt   # = make -C ubuntu build PROVIDERS=libvirt
#   make archlinux-test
#
# Catalogs (*.json) stay at the repo root, where GitHub Pages serves them.

include scripts/require-sh.mk

DISTROS := ubuntu archlinux gentoo rockylinux almalinux debian fedora alpine freebsd nixos endeavouros

.PHONY: $(DISTROS) clean

$(foreach d,$(DISTROS),$(d)-%):
	$(MAKE) -C $(firstword $(subst -, ,$@)) $(patsubst $(firstword $(subst -, ,$@))-%,%,$@)

clean: $(addsuffix -clean,$(DISTROS))
