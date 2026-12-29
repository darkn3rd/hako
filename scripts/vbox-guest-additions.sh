#!/usr/bin/env bash
# Install the VirtualBox Guest Additions from the ISO that Packer uploaded
# (runs in the guest as root, in the VirtualBox build only, after the
# distro's own scripts/guest-additions.sh has installed the compiler and
# kernel headers). Shared by the distros that build the modules from the ISO.
#
# The installer is unpacked first, to fix a bug in vboxguest's source before
# anything is compiled: on Linux 6.5 and later it calls pte_unmap(), which
# releases an RCU read lock, without having taken that lock. The kernel warns
# in rcu_sched_clock_irq() on some boots and hangs for good on others. The
# fixed source is what gets installed, so the modules rebuilt for a later
# kernel have the fix too.
# https://github.com/VirtualBox/virtualbox/issues/940
set -euxo pipefail

case $(uname -m) in
  aarch64) installer=VBoxLinuxAdditions-arm64.run arch=arm64 ;;
  *)       installer=VBoxLinuxAdditions.run       arch=amd64 ;;
esac

work=$(mktemp -d)
mkdir "$work/mnt" "$work/tree"
mount -o loop,ro /tmp/VBoxGuestAdditions.iso "$work/mnt"
sh "$work/mnt/$installer" --noexec --keep --nox11 --target "$work/installer"
umount "$work/mnt"

archive=$work/installer/VBoxGuestAdditions-$arch.tar.bz2
tar -xjf "$archive" -C "$work/tree"
src=$(echo "$work"/tree/src/vboxguest-*/vboxguest/r0drv/linux/memobj-r0drv-linux.c)
test -f "$src"
# Without __pte_map() this is a release that reads the page table another
# way, so leave it alone; the check at the end decides either way.
if grep -q '__pte_map(' "$src"; then
  test "$(grep -c '^ *pte_unmap(pEntry);' "$src")" -eq 1
  sed -i \
    -e '/^ *pte_unmap(pEntry);/i # if !RTLNX_VER_MIN(6,5,0) \&\& !RTLNX_RHEL_RANGE(9,4, 9,99) /* __pte_map() took no lock */' \
    -e '/^ *pte_unmap(pEntry);/a # endif' "$src"
  grep -B1 -A1 '^ *pte_unmap(pEntry);' "$src"
  (cd "$work/tree" && tar -cjf "$archive" --owner=0 --group=0 -- *)
fi

# The installer exits 2 when it cannot load modules into the running
# kernel (e.g. no X11); the modules are verified below instead.
(cd "$work/installer" && ./install.sh) || [ $? -eq 2 ]
rm -rf "$work" /tmp/VBoxGuestAdditions.iso

modinfo vboxsf vboxguest
# A module that unlocks RCU must also lock it.
ko=$(modinfo -n vboxguest)
test -f "$ko"
# grep sees no symbols in a compressed module, so unpack it first.
case $ko in *.xz) unpack="xz -dc" ;; *.zst) unpack="zstd -dc" ;; *.gz) unpack="gzip -dc" ;; *) unpack="cat" ;; esac
plain=$(mktemp)
$unpack "$ko" > "$plain"
if grep -q __rcu_read_unlock "$plain" && ! grep -q __rcu_read_lock "$plain"; then
  echo "$ko releases an RCU lock it never takes; some boots will hang" >&2
  exit 1
fi
rm -f "$plain"
usermod -aG vboxsf vagrant
