#!/bin/sh
# VirtualBox guest support: VBoxService and the guest driver from the
# virtualbox-ose-additions package (time sync, guest properties, clean
# shutdown). It is built for amd64 only; Vagrant has no VirtualBox shared
# folder support for FreeBSD either way, so the box uses rsync for that.
#
# Power-off on amd64: FreeBSD powers off through the UEFI runtime services
# (hw.efi.poweroff=1) when booted with UEFI, and under VirtualBox's x86 UEFI
# firmware that call never returns: shutdown -p stops after "Uptime: ..."
# and the VM keeps running (Packer's shutdown and vagrant halt time out).
# With hw.efi.poweroff=0 the kernel uses ACPI, which works. Set it for the
# box (loader tunable) and for this build's own shutdown (sysctl).
set -eux
export ASSUME_ALWAYS_YES=yes

case $(uname -m) in
  amd64)
    pkg install -y virtualbox-ose-additions-nox11
    sysrc vboxguest_enable=YES vboxservice_enable=YES
    install -d /boot/loader.conf.d
    printf '%s\n' '# VirtualBox UEFI never returns from the EFI power-off call; use ACPI.' \
      'hw.efi.poweroff="0"' > /boot/loader.conf.d/hako-virtualbox.conf
    sysctl hw.efi.poweroff=0 ;;
  *) echo "no VirtualBox guest additions for $(uname -m)" ;;
esac
