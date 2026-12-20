#!/usr/bin/env bash
# VirtualBox guest support. Alpine's kernel has the vboxguest and vboxsf
# modules on x86_64 (mainline Linux builds them only for x86), which is all
# Vagrant needs to mount a shared folder; the Guest Additions ISO's
# installer needs glibc, so it is not used. VBoxService (time sync, guest
# properties) comes from Alpine's virtualbox-guest-additions package. On
# arm64 there are no guest modules: the box's Vagrantfile uses rsync for
# the shared folder there.
#
# The package's /sbin/mount.vboxsf (7.0.22) is removed: when mount(8) runs
# it as the vboxsf helper, it ignores the uid= and gid= options Vagrant
# passes, so /vagrant is mounted root-only (0700) and the vagrant user
# cannot read it. Without the helper, mount(8) hands the options straight
# to the kernel's vboxsf, which applies them. Upgrading the package puts
# the helper back; delete it again if /vagrant turns root-only.
set -euxo pipefail
rm -f /tmp/VBoxGuestAdditions.iso

case $(uname -m) in
  x86_64)
    modinfo vboxguest vboxsf
    apk add virtualbox-guest-additions
    rm -f /sbin/mount.vboxsf
    rc-update add virtualbox-guest-additions default
    printf 'vboxsf\n' > /etc/modules-load.d/hako-vboxsf.conf ;;
  *) echo "no VirtualBox guest modules on $(uname -m); synced folders use rsync" ;;
esac
