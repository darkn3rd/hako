# hako/almalinux-10

A Vagrant box built from [AlmaLinux](https://almalinux.org/)'s official [GenericCloud image](https://wiki.almalinux.org/cloud/Generic-cloud.html). Build, test
and publish it from this directory; see the
[root README](../README.md#almalinux) for how it is built and what it holds.

## About AlmaLinux

[AlmaLinux](https://almalinux.org/) is a free, community-owned enterprise Linux distribution designed to be a drop-in replacement for Red Hat Enterprise Linux (RHEL). Any software or kernel module built for RHEL will run on AlmaLinux without modification. Unlike distributions that aim for strict bug-for-bug parity (see its [FAQ](https://wiki.almalinux.org/FAQ)), AlmaLinux leaves room to add its own improvements—such as shipping an `x86-64-v2` build in AlmaLinux 10 for older CPUs that RHEL 10 no longer supports.

## Challenges

### VirtualBox Guest Additions fail to build on AlmaLinux 10.3

**Symptom.** `make build` finishes the libvirt box, then the VirtualBox build
fails in `scripts/guest-additions.sh`:

```
dirops.c:1418:23: error: initialization of 'struct dentry * (*)(...)'
  from incompatible pointer type 'int (*)(...)'
...
modinfo: ERROR: Module vboxsf not found.
```

Seen with VirtualBox 7.2.14 and guest kernel `6.12.0-264.24.1.el10_3`.

**Cause.** In Linux 6.15, the `mkdir` operation in `struct inode_operations`
changed to return `struct dentry *` instead of `int`. The change came into
the 6.12 kernel through CentOS Stream 10: `6.12.0-124.el10` does not have it,
`6.12.0-250.el10` does. The AlmaLinux 10.3 kernel has it, but still reports
itself as 6.12.

Guest Additions 7.2.14 choose the `mkdir` signature by kernel version alone
(`#if RTLNX_VER_MIN(6,15,0)`), so on a kernel that says 6.12 they compile the
old `int` version. `dirops.c:1418` is the line `.mkdir = vbsf_inode_mkdir,`.
7.2.18 adds a check for the RHEL version (`RTLNX_RHEL_RANGE(10,3, 10,99)`).
See [VirtualBox issue 833](https://github.com/VirtualBox/virtualbox/issues/833).

**Rocky Linux is affected too.** Its 10.3 kernel has the same change. The
kernel headers (`kernel-devel`, aarch64) show:

| Kernel | `mkdir` returns |
|---|---|
| Rocky Linux 10.2, `6.12.0-211.74.1.el10_2` | `int` |
| Rocky Linux 10.3, `6.12.0-264.17.1.el10_3` | `struct dentry *` |
| AlmaLinux 10.3, `6.12.0-264.24.1.el10_3` | `struct dentry *` |

Both 10.3 kernels report 6.12 and RHEL 10.3, so Guest Additions 7.2.14 fail
on either.

The Rocky Linux box built on an Apple Silicon Mac on Nov 23, 2026 has
working `vboxsf`, but not because it escaped the problem. That box
(2026.11.23, kernel `6.12.0-264.17.1.el10_3`) holds Guest Additions 7.2.22:
`modinfo -F version vboxsf` in a fresh `vagrant up` of it prints
`7.2.22 r175245`. The build installs the Guest Additions ISO of the host's
VirtualBox, and nothing replaces them later (no `vagrant-vbguest` plugin on
that Mac), so that Mac already had a fixed VirtualBox when the box was
built. After this failure, and learning the fix was in 7.2.18, every build
host was upgraded to 7.2.22; the Rocky Linux box was built after that.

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
