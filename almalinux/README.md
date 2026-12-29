# hako/almalinux-10

A Vagrant box built from [AlmaLinux](https://almalinux.org/)'s official [GenericCloud image](https://wiki.almalinux.org/cloud/Generic-cloud.html). Build, test
and publish it from this directory; see the
[root README](../README.md#almalinux) for how it is built and what it holds.

## About AlmaLinux

[AlmaLinux](https://almalinux.org/) is a free, community-owned enterprise Linux distribution designed to be a drop-in replacement for Red Hat Enterprise Linux (RHEL). Any software or kernel module built for RHEL will run on AlmaLinux without modification. Unlike distributions that aim for strict bug-for-bug parity (see its [FAQ](https://wiki.almalinux.org/FAQ)), AlmaLinux leaves room to add its own improvements—such as shipping an `x86-64-v2` build in AlmaLinux 10 for older CPUs that RHEL 10 no longer supports.

## Tested

| Host | Arch | Provider | Boot modes | `make test` | Fixtures |
|---|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 5.0 s | `qemu-uefi` passes (4.4 s) |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 11.1 s | `virtualbox-uefi` passes (11.3 s) |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes | `qemu-bios`, `qemu-uefi` pass |
| macOS, Intel | amd64 | VirtualBox | BIOS, UEFI | passes; may need `MAX_BOOT=30` (see below) | `virtualbox-bios`, `virtualbox-uefi` pass |
| Linux | amd64, arm64 | vagrant-libvirt | — | not tested | not tested |
| Windows Server 2025 | amd64 | Hyper-V | UEFI | passes, boot 12.7 s; may need `MAX_BOOT=30` (see below) | `hyperv-uefi`, `hyperv-smb` pass |

`make test` includes Docker and fails a boot slower than 15 s (`MAX_BOOT`).
The arm64 results are from an M1 Max with VirtualBox 7.2.22 and QEMU 11.1.3,
at commit b09cada (2026-12-08). The amd64 results are from an Intel Core
i5-1038NG7 with VirtualBox 7.2.22, during the testing for
[PR 8](https://github.com/darkn3rd/hako/pull/8), which records no boot times.

On the Intel Mac, AlmaLinux on VirtualBox boots close to the 15 s limit (14.7 s,
15.1 s and 26.1 s in three runs), so `make test` can fail on boot time alone;
`MAX_BOOT=30` allows for it.

The Hyper-V results are from a Core i5-7300U with Vagrant 2.4.9 (2026-12-26).
There, too, the boot is close to the limit: 12.7 to 13.0 s in `make test` on an
idle host, but about 20 s in the fixtures, which have no limit, on a busy one.
Test one box at a time, or pass `MAX_BOOT=30`.

## Hyper-V

`make build PROVIDERS=hyperv` (amd64) makes a Hyper-V box from the finished
libvirt image; [the root README](../README.md#hyper-v) describes how it is
built and used. Everything in
[Rocky Linux's Hyper-V notes](../rockylinux/README.md#hyper-v) applies here:
the guest daemons that udev starts, the drivers listed for dracut, and the
Haswell or newer CPU on the Windows host. For an older CPU,
`make build X86_LEVEL=v2` builds the libvirt image from AlmaLinux's x86-64-v2
image; a Hyper-V box made from it hasn't been tested.

Nothing went wrong that was particular to AlmaLinux.

## Challenges

### VirtualBox Guest Additions fail to build on AlmaLinux 10.3

**Symptom.** `make build` finishes the libvirt box, then the VirtualBox build
fails in `../scripts/vbox-guest-additions.sh`:

```
dirops.c:1418:23: error: initialization of 'struct dentry * (*)(...)'
  from incompatible pointer type 'int (*)(...)'
...
modinfo: ERROR: Module vboxsf not found.
```

Seen with VirtualBox 7.2.14 and guest kernel `6.12.0-264.24.1.el10_3`.

**Cause.** RHEL backports newer kernel APIs into its older base kernel.
Every RHEL 10 kernel reports itself as 6.12, but each minor release brings
in features, drivers and API changes from newer upstream kernels, so RHEL
10.3's "6.12" is really 6.12 plus parts of 6.13 to 6.16. One of those
changes: in Linux 6.15, the `mkdir` operation in `struct inode_operations`
returns `struct dentry *` instead of `int`. It reached RHEL's 6.12 through
CentOS Stream 10 (`6.12.0-124.el10` does not have it, `6.12.0-250.el10`
does). The kernel headers (`kernel-devel`, aarch64) show it arriving with
10.3:

| Kernel | Reports | `mkdir` returns |
|---|---|---|
| Rocky Linux 10.2, `6.12.0-211.74.1.el10_2` | 6.12, RHEL 10.2 | `int` |
| Rocky Linux 10.3, `6.12.0-264.17.1.el10_3` | 6.12, RHEL 10.3 | `struct dentry *` |
| AlmaLinux 10.3, `6.12.0-264.24.1.el10_3` | 6.12, RHEL 10.3 | `struct dentry *` |

Guest Additions 7.2.14 choose the `mkdir` signature by kernel version alone
(`#if RTLNX_VER_MIN(6,15,0)`), so on a kernel that says 6.12 they compile the
old `int` version. `dirops.c:1418` is the line `.mkdir = vbsf_inode_mkdir,`.
7.2.18 adds a check for the RHEL version (`RTLNX_RHEL_RANGE(10,3, 10,99)`).
See [VirtualBox issue 833](https://github.com/VirtualBox/virtualbox/issues/833).

Rocky Linux 10.3 has the same kernel change, so it fails the same way. A
Rocky Linux box that built with working `vboxsf` does not contradict this:
it was built on a 10.2 kernel or with a fixed VirtualBox, and which one can
no longer be told.

**Fix.** Upgrade VirtualBox on the build host to 7.2.18 or later, whose
[changelog](https://www.virtualbox.org/wiki/Changelog-7.2) lists support for
the RHEL 10.3 kernel. The build uses the Guest Additions ISO that ships with
the installed VirtualBox, so nothing in this directory has to change. On a Mac
with Homebrew:

```bash
brew upgrade --cask virtualbox
```

On Debian/Ubuntu, this installs or upgrades it from Oracle's apt repository:

```bash
mise run deps --virtualbox
```

To build only the VirtualBox box from a libvirt image you already have, pass
that image's version:

```bash
make build PROVIDERS=virtualbox VERSION=YYYY.MM.DD
```

**Lesson: test for the feature, not the version.** On RHEL, a kernel version
number does not say which kernel APIs exist: a RHEL kernel can behave
differently from an upstream kernel with the same version. Anyone writing
or maintaining a driver or kernel module built outside the kernel should
expect this:

- **Enterprise and vendor kernels backport.** RHEL keeps one base version
  per major release and backports into it, and so do CentOS Stream (where
  the backports land first) and the RHEL rebuilds: Rocky Linux, AlmaLinux,
  Oracle Linux. SUSE's SLES kernels do the same, and
  so do Android's GKI kernels. Kernels that follow upstream stable releases
  (Debian, Fedora, Arch, Ubuntu's main kernels) mostly backport fixes, not
  API changes, so there a version number is a fair guide.
- **Version checks then need a vendor check too.** RHEL's headers define
  `RHEL_MAJOR`, `RHEL_MINOR` and `RHEL_RELEASE_CODE` (with
  `RHEL_RELEASE_VERSION(a,b)` to compare against) in
  `include/generated/uapi/linux/version.h`. VirtualBox's fix uses them, and
  each later backport needs another such check, release by release.
- **Feature tests don't.** Projects that build against many kernels compile
  small test programs against the target kernel's headers and use whatever
  API compiles: OpenZFS in its configure step (`config/kernel-*.m4`), and
  NVIDIA's kernel modules with `conftest.sh`. A backport then simply looks
  like the newer kernel, with no special case for the distro.

### Boot takes 15 s longer on a Linux host with vagrant-libvirt

**Symptom.** Every other check passes, but `make test` ends with:

```
FAIL: boot took 24.3s, over 15s
```

`systemd-analyze blame` in the guest shows `rsyslog.service` taking
15 seconds:

```
15.056s rsyslog.service
```

Seen on a Pop!_OS (Ubuntu) host with vagrant-libvirt. The Rocky Linux box had
the same problem; see
[its README](../rockylinux/README.md#boot-takes-15-s-longer-on-a-linux-host-with-vagrant-libvirt)
for how it was tracked down.

**Cause.** rsyslog looks up the box's own hostname, `hako`, when it starts,
and that lookup takes 15 seconds. `/etc/hosts` has no entry for `hako`, and
`nsswitch.conf` lists `hosts: files dns myhostname`, so the lookup goes to
DNS before `myhostname` can answer it locally. libvirt's dnsmasq answers the
IPv4 query for `hako` at once but leaves the IPv6 query to time out.

**Fix.** `scripts/base.sh` adds the hostname to `/etc/hosts` at build time:

```
127.0.1.1   hako
::1         hako
```
