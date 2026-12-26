#!/usr/bin/env bash
# Hyper-V guest setup shared by every distro (runs in the guest as root, in
# the Hyper-V build only, after the distro's own scripts/hyperv.sh has
# installed the KVP daemon and cifs-utils).
#
# The image is built under QEMU, so nothing in this build would notice a box
# that cannot find its disk on Hyper-V. Put the VMBus drivers in the
# initramfs by name, for this kernel and later ones, and check the result.
set -euxo pipefail

kernel=$(uname -r)
drivers="hv_vmbus hv_storvsc hv_netvsc"

initramfs=
for f in "/boot/initramfs-$kernel.img" "/boot/initrd.img-$kernel"; do
  if [ -f "$f" ]; then initramfs=$f; break; fi
done
[ -n "$initramfs" ] || { echo "no initramfs for $kernel in /boot" >&2; exit 1; }

# modinfo also knows drivers built into the kernel.
for m in $drivers cifs; do
  modinfo -k "$kernel" "$m" >/dev/null || { echo "kernel $kernel has no $m driver" >&2; exit 1; }
done

# dracut first: Ubuntu's image has initramfs-tools' commands too, but builds
# its initramfs with dracut.
listing=$(mktemp)
if command -v dracut >/dev/null; then
  install -d -m 0755 /etc/dracut.conf.d
  printf '# Added by hako: boot from a Hyper-V disk.\nadd_drivers+=" %s "\n' "$drivers" \
    > /etc/dracut.conf.d/90-hako-hyperv.conf
  dracut --force "$initramfs" "$kernel"
  lsinitrd "$initramfs" > "$listing"
else
  printf '# Added by hako: boot from a Hyper-V disk.\n' >> /etc/initramfs-tools/modules
  printf '%s\n' $drivers >> /etc/initramfs-tools/modules
  update-initramfs -u -k "$kernel"
  lsinitramfs "$initramfs" > "$listing"
fi
for m in $drivers; do
  grep -Eq "/$m\.ko(\.[a-z0-9]+)?$" "$listing" ||
    grep -q "/$m\.ko$" "/lib/modules/$kernel/modules.builtin" ||
    { echo "$m is neither in $initramfs nor built into the kernel" >&2; exit 1; }
done
rm -f "$listing"

# Vagrant asks Hyper-V for the VM's address, which Hyper-V only knows from
# the KVP daemon in the guest. udev or multi-user.target starts it when
# /dev/vmbus/hv_kvp appears, so it does not run in this build.
systemctl cat hv-kvp-daemon.service >/dev/null 2>&1 ||
  systemctl cat hypervkvpd.service >/dev/null 2>&1 ||
  { echo "no Hyper-V KVP daemon unit" >&2; exit 1; }

# Vagrant's shared folders on Hyper-V are SMB mounts.
command -v mount.cifs
