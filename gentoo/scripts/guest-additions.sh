#!/usr/bin/env bash
# VirtualBox guest support (runs as root, VirtualBox build only).
#
# The cloud image's kernel (sys-kernel/gentoo-kernel, built from source by
# Gentoo's release engineering) has no vboxguest or vboxsf driver and ships
# no build tree to compile them against: /lib/modules/<version>/build points
# at a directory that no longer exists. So the VirtualBox box swaps it for
# sys-kernel/gentoo-kernel-bin, the same distribution kernel prebuilt, which
# installs a prepared tree in /usr/src/linux-<version>-gentoo-dist-bin. Its
# config has no VirtualBox drivers either; the modules come from
# app-emulation/virtualbox-guest-modules, built out of tree against that
# tree, and the services and mount.vboxsf from
# app-emulation/virtualbox-guest-additions. Both are compiled here, from
# VirtualBox's source (a few minutes); their build tools come prebuilt from
# the binhost.
#
# The modules package has USE=dist-kernel, so Portage rebuilds the modules
# after every gentoo-kernel-bin update. The keyword and USE files and the
# patch below stay in the box so that updates inside a VM keep working.
set -euxo pipefail

old_kernel=$(uname -r)
echo "booted kernel: $old_kernel"

# Portage needs the ebuild repository; the image ships none (cleanup.sh
# deletes it again).
emerge-webrsync --quiet

# The guest packages, and two of their build tools on arm64, are only in
# Gentoo's testing branch (~arch).
case $(uname -m) in
  x86_64)  kw='~amd64' ;;
  aarch64) kw='~arm64' ;;
  *) echo "unsupported machine $(uname -m)" >&2; exit 1 ;;
esac
install -d -m 0755 /etc/portage/package.accept_keywords /etc/portage/package.use
cat > /etc/portage/package.accept_keywords/hako-virtualbox <<EOF
# Added by hako: VirtualBox guest support is only in the testing branch.
app-emulation/virtualbox-guest-additions $kw
app-emulation/virtualbox-guest-modules $kw
dev-build/kbuild $kw
sys-devel/bin86 $kw
EOF
cat > /etc/portage/package.use/hako-virtualbox <<'EOF'
# Added by hako: rebuild the VirtualBox guest modules on every kernel update.
app-emulation/virtualbox-guest-modules dist-kernel
EOF

# vboxguest releases an RCU lock it never took, which hangs some boots (see
# the patch). Portage applies patches in this directory to every build of the
# package, and stops if one no longer applies: when a VirtualBox release has
# the fix, delete the patch.
install -d -m 0755 /etc/portage/patches/app-emulation/virtualbox-guest-modules
install -m 0644 /tmp/hako/vboxguest-rcu-unlock.patch \
  /etc/portage/patches/app-emulation/virtualbox-guest-modules/

# Swap the kernel: install the prebuilt one (installkernel writes its
# kernel and initramfs to /boot), then remove the image's own.
emerge --quiet sys-kernel/gentoo-kernel-bin
emerge --deselect sys-kernel/gentoo-kernel
emerge --depclean --quiet sys-kernel/gentoo-kernel
! portageq has_version / sys-kernel/gentoo-kernel
rm -f "/boot/kernel-$old_kernel" "/boot/initramfs-$old_kernel.img" \
  "/boot/config-$old_kernel" "/boot/System.map-$old_kernel"
rm -rf "/lib/modules/$old_kernel"
test "$(ls /lib/modules | wc -l)" -eq 1
kernel=$(ls /lib/modules)
echo "box kernel: $kernel"

MAKEOPTS="-j$(nproc)" emerge --quiet app-emulation/virtualbox-guest-additions
modinfo -k "$kernel" vboxguest vboxsf
# The patched driver has no RCU unlock left in it.
ko=$(modinfo -k "$kernel" -n vboxguest)
test -f "$ko"
# grep sees no symbols in a compressed module, so unpack it first.
case $ko in *.xz) unpack="xz -dc" ;; *.zst) unpack="zstd -dc" ;; *.gz) unpack="gzip -dc" ;; *) unpack="cat" ;; esac
plain=$(mktemp)
$unpack "$ko" > "$plain"
if grep -q __rcu_read_unlock "$plain"; then
  echo "$ko still releases an RCU lock it never took" >&2
  exit 1
fi
rm -f "$plain"
command -v mount.vboxsf VBoxControl

# VBoxService (time sync, guest properties). The unit only starts when
# systemd detects VirtualBox (ConditionVirtualization=oracle), which it does
# from DMI data, and VirtualBox's Arm VMs have none: systemd-detect-virt says
# "none" there and the service never runs. Check for VirtualBox's PCI vendor
# (0x80ee, the guest device vboxguest binds to) instead, on both
# architectures; ExecCondition skips the unit rather than failing it.
install -d -m 0755 /etc/systemd/system/virtualbox-guest-additions.service.d
cat > /etc/systemd/system/virtualbox-guest-additions.service.d/hako.conf <<'EOF'
# Added by hako: detect VirtualBox by its PCI vendor, not DMI data (which
# VirtualBox's Arm VMs lack, so ConditionVirtualization=oracle never matches).
[Unit]
ConditionVirtualization=

[Service]
ExecCondition=/bin/sh -c "grep -qsx 0x80ee /sys/bus/pci/devices/*/vendor"
EOF
systemctl enable virtualbox-guest-additions.service

# Write grub.cfg for the new kernel only, then check, as base.sh does, that
# every kernel and initrd it names exists on /boot.
grub-mkconfig -o /boot/grub/grub.cfg
! grep -F "$old_kernel" /boot/grub/grub.cfg
for f in $(awk '$1 == "linux" { print $2 } $1 == "initrd" { for (i = 2; i <= NF; i++) print $i }' \
             /boot/grub/grub.cfg | sort -u); do
  test -f "/boot$f" || { echo "grub.cfg names /boot$f, which does not exist" >&2; exit 1; }
done
ls -l /boot
