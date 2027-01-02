# Read after a distro's Makefile by scripts/test-results, to print the settings
# that Makefile worked out, as shell assignments:
#
#   make -C rockylinux -f Makefile -f ../scripts/print-settings.mk print-settings
.PHONY: print-settings
print-settings:
	@printf "%s='%s'\n" \
	  BOX "$(BOX)" ARCH "$(ARCH)" VERSION "$(VERSION)" PROVIDERS "$(strip $(PROVIDERS))" \
	  LIBVIRT_VAGRANT "$(LIBVIRT_VAGRANT)" DOCKER_TEST "$(DOCKER_TEST)"
