# hako/nixos-26.05

A Vagrant box of NixOS 26.05, installed with NixOS's own tools.
Build, test and publish it from this directory; see the
[root README](../README.md#nixos) for how it is built and what it holds.

## About NixOS

NixOS is a Linux distribution built on the Nix package manager: the whole
system, from packages to services, users and the boot loader, is described
in `/etc/nixos/configuration.nix` and built from it by `nixos-rebuild`.
Every rebuild is a new generation that can be booted or rolled back. NixOS
publishes no cloud image, so the box is installed from a Debian helper VM
with `nixos-install`, as the NixOS manual describes for installing from
another distribution. The box's configuration is in
[`nixos/configuration.nix`](nixos/configuration.nix).

## Tested

| Host | Arch | Provider | Boot modes | `make test` |
|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 5.5 s |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 4.5 s |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes, boot 6.6 s |
| macOS, Intel | amd64 | VirtualBox | UEFI | passes, boot 10.1 s |
| Linux (Pop!_OS 22.04) | amd64 | vagrant-libvirt | BIOS, UEFI | passes, boot 5.4 s |
| Linux (Pop!_OS 22.04) | amd64 | VirtualBox | BIOS, UEFI | passes, boot 7.0 s |

`make test` includes Docker's kernel check and fails a boot slower than 15 s
(`MAX_BOOT`). The amd64 disk is hybrid: each BIOS and UEFI mode listed was
booted with the firmware set in the Vagrantfile, checked inside the guest
(`/sys/firmware/efi`) and checked again after `vagrant reload`. The arm64
results are from an Apple Silicon Mac with VirtualBox 7.2.22; the amd64
results from an Intel Core i5-1038NG7 Mac (VirtualBox 7.2.22, QEMU 11.0.1)
and a Pop!_OS 22.04 PC (VirtualBox 7.2.24, QEMU 6.2), during the testing for
[PR 14](https://github.com/darkn3rd/hako/pull/14).

## Challenges

### One boot loader for BIOS and UEFI, on any disk name

**Symptom.** With no firmware set in the Vagrantfile, vagrant-libvirt and
vagrant-qemu start an x86_64 guest with SeaBIOS. The box first used
systemd-boot, which is UEFI only, so it did not boot that way.

**Cause.** NixOS can install GRUB for BIOS as well as UEFI, but for BIOS it
needs the disk's device name (`boot.loader.grub.device`), and it runs
`grub-install` on that device at every `nixos-rebuild`. The name is not the
same everywhere: the disk is `/dev/vdb` when the box is built, `/dev/vda`
under QEMU and `/dev/sda` under VirtualBox. A rebuild in a VM with the wrong
name fails.

**Fix.** On amd64 the box uses GRUB, installed by NixOS for EFI only
(`device = "nodev"`, `efiInstallAsRemovable = true`), so NixOS never needs a
device name. NixOS still writes `/boot/grub/grub.cfg` on every rebuild. The
disk also has a 1 MiB BIOS boot partition in the gap before the ESP
(partition 3, so the ESP and root stay partitions 1 and 2).
`scripts/install.sh` installs GRUB's `i386-pc` core image into it once, from
the same channel, and that image reads the same `grub.cfg`. Both modes
therefore boot whichever generation is current, and no rebuild touches the
BIOS part. GRUB uses the text console only, because its graphical terminal
resets BIOS VMs that have no video device. arm64 is UEFI only and keeps
systemd-boot.
