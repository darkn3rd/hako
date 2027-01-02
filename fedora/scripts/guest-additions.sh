#!/usr/bin/env bash
# What the VirtualBox Guest Additions need to build their kernel modules
# (../scripts/vbox-guest-additions.sh installs them next). Fedora's kernel
# has the vboxguest/vboxsf modules only on x86, and the ISO's match the
# installed VirtualBox. The compiler and kernel-devel stay installed so the
# modules rebuild when the guest kernel is upgraded (kernel-devel is an
# install-only package, so dnf upgrade brings the matching one with each new
# kernel).
set -euxo pipefail

dnf -y install gcc make perl bzip2 tar elfutils-libelf-devel "kernel-devel-$(uname -r)"
