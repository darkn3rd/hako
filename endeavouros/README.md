# hako/endeavouros

A Vagrant box of EndeavourOS, installed onto an Arch Linux root file system.
Build, test and publish it from this directory; see the
[root README](../README.md#endeavouros) for how it is built and what it
holds.

## About EndeavourOS

EndeavourOS is a rolling-release distribution based on Arch Linux: Arch's
own packages, plus a small repository of its own (branding, update and
mirror tools, `yay`). Its ISO boots a graphical installer, and it publishes
no cloud image, so the box is built the way EndeavourOS ARM is installed:
an Arch (or Arch Linux ARM) root file system with the `[endeavouros]`
repository added on top. The box has no desktop and boots to
`multi-user.target`.

## Tested

| Host | Arch | Provider | Boot modes | `make test` |
|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 9.8 s |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 8.8 s |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes, boot 12.8 s |
| macOS, Intel | amd64 | VirtualBox | UEFI | passes, boot 12.1 s |
| Linux (Pop!_OS 22.04) | amd64 | vagrant-libvirt | BIOS, UEFI | passes, boot 8.5 s |
| Linux (Pop!_OS 22.04) | amd64 | VirtualBox | BIOS, UEFI | passes, boot 10.3 to 13.7 s |

`make test` includes Docker's kernel check and fails a boot slower than 15 s
(`MAX_BOOT`). About 4 s of every first boot is pacman's keyring being made
for that VM (see below). The amd64 disk is hybrid: each BIOS and UEFI mode listed was
booted with the firmware set in the Vagrantfile, checked inside the guest
(`/sys/firmware/efi`) and checked again after `vagrant reload`. The arm64
results are from an Apple Silicon Mac with VirtualBox 7.2.22; the amd64
results from an Intel Core i5-1038NG7 Mac (VirtualBox 7.2.22, QEMU 11.0.1)
and a Pop!_OS 22.04 PC (VirtualBox 7.2.24, QEMU 6.2), during the testing for
[PR 13](https://github.com/darkn3rd/hako/pull/13).

## Challenges

### No UEFI boot loader on amd64

**Symptom.** The first amd64 box never booted under UEFI: the firmware went
through its boot options and fell back to PXE. `/boot/EFI/BOOT` on the ESP
was empty, yet `bootctl install` had succeeded and the build passed.

**Cause.** `scripts/install.sh` unpacked the root file system with
`--exclude '*/boot/*'`, to leave out the tarball's `/boot` (pacman installs
the kernel onto the ESP). In bsdtar's patterns `*` also matches `/`, so this
also left out `/usr/lib/systemd/boot/efi`, where `systemd-bootx64.efi`
lives. pacman then saw `systemd` as already installed and up to date, and
did not put the files back. `bootctl` found nothing to copy and, running in
a chroot, did not report that as an error. On arm64 the Arch Linux ARM
tarball ships an older `systemd`, which the build upgrades, and the upgrade
put the files back. That hid the problem there.

**Fix.** The tarball is unpacked in full and its `/boot` emptied afterwards.
The build now fails if `EFI/BOOT/BOOTX64.EFI` (or `BOOTAA64.EFI`) is missing
after `bootctl install`.

### vagrant-libvirt and vagrant-qemu boot amd64 with BIOS

**Symptom.** With no firmware set in the Vagrantfile, vagrant-libvirt and
vagrant-qemu start an x86_64 guest with SeaBIOS. A disk with only an EFI
system partition does not boot that way.

**Fix.** On amd64 the disk is hybrid. It has a 1 MiB BIOS boot partition in
the gap before the ESP, partition 3, so the ESP and root stay partitions 1
and 2. GRUB's `i386-pc` core image is installed into that partition. Its
`grub.cfg` on the ESP is fixed: it boots `/vmlinuz-linux` and
`/initramfs-linux.img`, the same files as the systemd-boot entry, and kernel
upgrades keep those names. It uses the text console only, because GRUB's
graphical terminal resets BIOS VMs that have no video device. UEFI still
boots with systemd-boot.

### A stalled mirror fails the whole install

**Symptom.** The amd64 build failed at random in
`pacman -S eos-hooks eos-update eos-rankmirrors yay`, with
`Operation too slow` errors from `mirror.b-interactive.com.au`.

**Cause.** The `endeavouros-mirrorlist` package lists its mirrors
alphabetically by country, so Australia comes first. When that mirror
stalled, pacman gave up on it but failed the downloads already in progress,
and with them the transaction.

**Fix.** For the build only, the mirror the keyring is fetched from
(belnet) goes first in the list. The packaged mirror list is put back,
unchanged, before the box is finished.

### A slow first boot from the pacman keyring

**Symptom.** One amd64 VirtualBox `make test` run failed with a 15.3 s
boot, just over `MAX_BOOT`. Other runs of the same box took 10.5 to 14.4 s,
and EndeavourOS was the slowest box under every provider.

**Cause.** `systemd-analyze` put almost all of the time in
`hako-pacman-init.service`, which gives each VM its own pacman master key
and signs the trusted packager keys with it. sshd waits for it, so a
provisioner's first `pacman` command finds the keyring ready; without the
unit, sshd was ready at 1.6 s (libvirt) and 3.7 s (VirtualBox). The unit
took 5.8 s under libvirt and 8.7 s under VirtualBox:

| Step | Time (libvirt, 1 vCPU) |
|---|---|
| `pacman-key --init`: a 4096-bit RSA master key | 1.7 to 2.7 s |
| `--populate`: sign the 12 trusted keys (5 Arch, 7 EndeavourOS) | about 4 s |
| Disable the revoked keys, update the trust database | 0.4 s |

The Arch box signs only Arch's 5 trusted keys, which is why EndeavourOS is
slower.

**Fix.** The unit makes the master key itself first, as ed25519, which
takes milliseconds; `pacman-key --init` then keeps it instead of making an
RSA key. The keyring ends up the same: 190 keys, the 12 trusted keys
signed. The key is still made on each VM's first boot, since a package
signed with it would be trusted. Under libvirt the unit now takes 4.4 s and
the boot 7.6 s (was 9.1 s). Under VirtualBox userspace dropped to 6.7 to
8.5 s (was 7.8 to 11.8 s) and three runs in a row passed (12.4 to 13.7 s),
but the kernel and initrd times there vary by a few seconds from run to
run, so that box still runs closer to the limit than the others. Signing
the 12 keys is now most of the unit's time.
