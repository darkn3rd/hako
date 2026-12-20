# hako/alpine-3.24

A Vagrant box built from Alpine Linux's official cloud-init image.
Build, test and publish it from this directory; see the
[root README](../README.md#alpine-linux) for how it is built and what it
holds.

## About Alpine Linux

Alpine Linux is a small, security-minded distribution built on musl libc
and BusyBox, with OpenRC as its init system and `apk` as its package
manager. Its `linux-virt` kernel is trimmed for virtual machines, which
makes this the smallest hako box (about 0.13 GB). Alpine is common as a
container base image; this box runs it as a full VM.

## Tested

| Host | Arch | Provider | Boot modes | `make test` |
|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 8.5 s |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 6.8 s |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes, boot 13.5 s |
| macOS, Intel | amd64 | VirtualBox | BIOS, UEFI | passes, boot 12.4 s |
| Linux (Pop!_OS 22.04) | amd64 | vagrant-libvirt | BIOS, UEFI | passes, boot 13.8 s |
| Linux (Pop!_OS 22.04) | amd64 | VirtualBox | UEFI | passes, boot 8.4 s |

Boot time is from kernel start to sshd's start (OpenRC has no
`systemd-analyze`). `make test` includes Docker's kernel check and fails a
boot slower than 15 s (`MAX_BOOT`). The amd64 disk boots either way, as
the cloud image does: each BIOS and UEFI mode listed was booted with the
firmware set in the Vagrantfile, checked inside the guest
(`/sys/firmware/efi`) and checked again after `vagrant reload`. The arm64
results are from an Apple Silicon Mac with VirtualBox 7.2.22; the amd64
results from an Intel Core i5-1038NG7 Mac (VirtualBox 7.2.22, QEMU 11.0.1)
and a Pop!_OS 22.04 PC (VirtualBox 7.2.24, QEMU 6.2), during the testing for
[PR 10](https://github.com/darkn3rd/hako/pull/10).

## Challenges

### Docker's kernel check fails on amd64

**Symptom.** `make test` failed on every amd64 box: Moby's
`check-config.sh` reported `CONFIG_IP_NF_FILTER`, `CONFIG_IP_NF_NAT`,
`CONFIG_IP_NF_MANGLE`, `CONFIG_IP_NF_RAW`,
`CONFIG_IP_NF_TARGET_MASQUERADE` and their IPv6 counterparts as missing.
arm64 passed.

**Cause.** Alpine's x86_64 kernel configs (`virt` and `lts` alike) leave out
`CONFIG_NETFILTER_XTABLES_LEGACY`, so the legacy iptables tables are not
built. The aarch64 `virt` config still has them. Docker does not need them:
on the amd64 box, Docker 29.9.3 (`apk add docker`) with iptables-nft ran
containers with outbound network, served a published port and created a
user network, using `nf_tables`, `nft_compat`, `nft_chain_nat` and the
`xt_*` matches, and no legacy module.

**Fix.** On x86_64 only, `scripts/test-box.sh` allows just the
`CONFIG_IP_NF_*` and `CONFIG_IP6_NF_*` items to be missing, and loads the
nf_tables modules instead of the legacy ones. Any other missing required
feature still fails the test, and arm64 is checked as before.

### The VirtualBox shared folder is root-only

**Symptom.** On amd64 VirtualBox, `/vagrant` mounted, but as `root:root`
with mode 0700, so the `vagrant` user could not read it.

**Cause.** Vagrant mounts the folder with `uid=` and `gid=` options. When
`mount(8)` runs the `virtualbox-guest-additions` package's
`/sbin/mount.vboxsf` (7.0.22) as the vboxsf helper, the helper drops those
options. Mounting with `mount -i` (no helper), or calling `mount.vboxsf`
directly with the same options, gives the right owner.

**Fix.** `scripts/guest-additions.sh` removes `/sbin/mount.vboxsf`, so
`mount(8)` passes the options to the kernel's vboxsf itself. An upgrade of
`virtualbox-guest-additions` puts the helper back; the script notes this.
