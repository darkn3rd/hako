# hako/freebsd-15.1

A Vagrant box built from FreeBSD's official BASIC-CLOUDINIT VM image.
Build, test and publish it from this directory; see the
[root README](../README.md#freebsd) for how it is built and what it holds.

## About FreeBSD

FreeBSD is a complete BSD operating system, not a Linux distribution: the
kernel and the base system (libc, userland, `rc.d` init) are developed and
released together, and third-party software comes from `pkg`. Since
FreeBSD 15 the base system can also be installed and updated as packages.
The box is built from the BASIC-CLOUDINIT image, which has a UFS root and
FreeBSD's own `nuageinit` for cloud-init seeds.

## Tested

| Host | Arch | Provider | Boot modes | `make test` |
|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 4.0 s |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 6.0 s |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes, boot 5.0 s |
| macOS, Intel | amd64 | VirtualBox | BIOS, UEFI | passes, boot 11.0 s |
| Linux (Pop!_OS 22.04) | amd64 | vagrant-libvirt | BIOS, UEFI | passes, boot 9.0 s |
| Linux (Pop!_OS 22.04) | amd64 | VirtualBox | UEFI | passes, boot 8.0 s |

Boot time is from `kern.boottime` to sshd's start. FreeBSD is not Linux, so
`make test` has no container check; it fails a boot slower than 15 s
(`MAX_BOOT`). The amd64 disk boots either way, as the official image does:
each BIOS and UEFI mode listed was booted with the firmware set in the
Vagrantfile, checked inside the guest (`machdep.bootmethod`) and checked
again after `vagrant reload`. The arm64 results are from an Apple Silicon
Mac with VirtualBox 7.2.22; the amd64 results from an Intel Core i5-1038NG7
Mac (VirtualBox 7.2.22, QEMU 11.0.1) and a Pop!_OS 22.04 PC (VirtualBox
7.2.24, QEMU 6.2), during the testing for
[PR 12](https://github.com/darkn3rd/hako/pull/12).

## Challenges

### The amd64 VirtualBox VM never powers off

**Symptom.** The amd64 VirtualBox build failed on both hosts with
`Timeout while waiting for machine to shutdown`. On the VM's screen,
`shutdown -p` got as far as printing `Uptime: ...` and stopped there, with
the VM still running. `vagrant halt` hung the same way.

**Cause.** Timing `shutdown -p now` on the build's VM narrowed it down:

| Setup | Result |
|---|---|
| As built (UEFI, xHCI USB keyboard and mouse) | hangs |
| `hw.usb.no_shutdown_wait=1` | hangs |
| PS/2 keyboard and mouse, no USB | hangs |
| `hw.efi.poweroff=0` | powers off in 8 s |
| BIOS firmware | powers off in 8 s |

When FreeBSD boots with UEFI, it powers off through the EFI runtime
services by default (`hw.efi.poweroff=1`). Under VirtualBox's x86 UEFI
firmware that call never returns. QEMU's UEFI firmware (the libvirt box)
and arm64 VirtualBox are not affected.

**Fix.** On amd64, `scripts/guest-additions.sh` (VirtualBox build only)
writes `hw.efi.poweroff="0"` to `/boot/loader.conf.d/hako-virtualbox.conf`,
so the kernel powers off through ACPI. It also sets the sysctl for the
build's own shutdown.
