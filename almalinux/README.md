# hako/almalinux-10

A Vagrant box built from AlmaLinux's official GenericCloud image. Build, test
and publish it from this directory; see the
[root README](../README.md#almalinux) for how it is built and what it holds.

## About AlmaLinux

AlmaLinux aims to be ABI (application binary interface) compatible with Red
Hat Enterprise Linux (RHEL): software and kernel modules built for RHEL should
run on it. It does not promise to match RHEL bug for bug (see its
[FAQ](https://wiki.almalinux.org/FAQ)), which leaves it room to differ. One
example is its extra x86-64-v2 build for older CPUs, which RHEL 10 does not
support.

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

**Cause.** The RHEL 10.3 kernel includes API changes backported from Linux
6.15 and 6.16, but still reports itself as 6.12. The Guest Additions chose
their code by kernel version number, so `vboxsf` (shared folders) was compiled
against the old API. See
[VirtualBox issue 833](https://github.com/VirtualBox/virtualbox/issues/833).

**Fix.** Upgrade VirtualBox on the build host to 7.2.18 or later, whose
[changelog](https://www.virtualbox.org/wiki/Changelog-7.2) lists support for
the RHEL 10.3 kernel. The build uses the Guest Additions ISO that ships with
the installed VirtualBox, so nothing in this directory has to change. On a Mac
with Homebrew:

```bash
brew upgrade --cask virtualbox
```

To build only the VirtualBox box from a libvirt image you already have, pass
that image's version:

```bash
make build PROVIDERS=virtualbox VERSION=YYYY.MM.DD
```
