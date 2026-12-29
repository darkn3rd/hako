#!/usr/bin/env bash
# Hyper-V guest setup shared by every distro (runs in the guest as root, in
# the Hyper-V build only, after the distro's own scripts/hyperv.sh has
# installed the KVP daemon and cifs-utils).
#
# On macOS and Linux the image is built under QEMU, so nothing in that build
# would notice a box that cannot find its disk on Hyper-V. Put the VMBus drivers in the
# initramfs by name, for every installed kernel and later ones, and check the
# result. Not only for the running kernel: with a base image from an earlier
# day, installing Ubuntu's KVP daemon also installs a newer kernel, and that
# is the one the box boots.
set -euxo pipefail

drivers="hv_vmbus hv_storvsc hv_netvsc"

# dracut first: Ubuntu's image has initramfs-tools' commands too, but builds
# its initramfs with dracut.
if command -v dracut >/dev/null; then
  install -d -m 0755 /etc/dracut.conf.d
  printf '# Added by hako: boot from a Hyper-V disk.\nadd_drivers+=" %s "\n' "$drivers" \
    > /etc/dracut.conf.d/90-hako-hyperv.conf
else
  printf '# Added by hako: boot from a Hyper-V disk.\n' >> /etc/initramfs-tools/modules
  # shellcheck disable=SC2086  # one driver per line
  printf '%s\n' $drivers >> /etc/initramfs-tools/modules
fi

listing=$(mktemp)
running=
for initramfs in /boot/initramfs-*.img /boot/initrd.img-*; do
  kernel=${initramfs#/boot/initrd.img-}
  kernel=${kernel#/boot/initramfs-}
  kernel=${kernel%.img}
  # Skip an unmatched pattern, and images that are not for an installed
  # kernel (rescue, kdump).
  if [ ! -f "$initramfs" ] || [ ! -d "/lib/modules/$kernel/kernel" ]; then continue; fi
  if [ "$kernel" = "$(uname -r)" ]; then running=1; fi

  # modinfo also knows drivers built into the kernel.
  for m in $drivers cifs; do
    modinfo -k "$kernel" "$m" >/dev/null || { echo "kernel $kernel has no $m driver" >&2; exit 1; }
  done
  if command -v dracut >/dev/null; then
    dracut --force "$initramfs" "$kernel"
    lsinitrd "$initramfs" > "$listing"
  else
    update-initramfs -u -k "$kernel"
    lsinitramfs "$initramfs" > "$listing"
  fi
  for m in $drivers; do
    grep -Eq "/$m\.ko(\.[a-z0-9]+)?$" "$listing" ||
      grep -q "/$m\.ko$" "/lib/modules/$kernel/modules.builtin" ||
      { echo "$m is neither in $initramfs nor built into the kernel" >&2; exit 1; }
  done
done
rm -f "$listing"
[ -n "$running" ] || { echo "no initramfs for $(uname -r) in /boot" >&2; exit 1; }

# Vagrant asks Hyper-V for the VM's address, which Hyper-V only knows from
# the KVP daemon in the guest. udev or multi-user.target starts it when
# /dev/vmbus/hv_kvp appears, so it does not run in a build under QEMU.
systemctl cat hv-kvp-daemon.service >/dev/null 2>&1 ||
  systemctl cat hypervkvpd.service >/dev/null 2>&1 ||
  { echo "no Hyper-V KVP daemon unit" >&2; exit 1; }

# Vagrant's shared folders on Hyper-V are SMB mounts.
command -v mount.cifs
