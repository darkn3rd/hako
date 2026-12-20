# hako/fedora-45

A Vagrant box built from Fedora's official Cloud Base Generic image.
Build, test and publish it from this directory; see the
[root README](../README.md#fedora) for how it is built and what it holds.

## About Fedora

Fedora is the community distribution sponsored by Red Hat, and the upstream
of CentOS Stream and so of Red Hat Enterprise Linux. It releases about every
six months with recent kernels and toolchains. The Cloud Base image uses a
Btrfs root file system (compressed with zstd), NetworkManager and SELinux in
enforcing mode, and the box keeps all three.

## Tested

| Host | Arch | Provider | Boot modes | `make test` |
|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 5.3 s |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 4.3 s |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes, boot 8.7 s |
| macOS, Intel | amd64 | VirtualBox | BIOS, UEFI | passes, boot 8.3 s |
| Linux (Pop!_OS 22.04) | amd64 | vagrant-libvirt | BIOS, UEFI | passes, boot 7.2 s |
| Linux (Pop!_OS 22.04) | amd64 | VirtualBox | UEFI | passes, boot 7.5 s |

`make test` includes Docker's kernel check and fails a boot slower than 15 s
(`MAX_BOOT`). The amd64 disk is hybrid: each BIOS and UEFI mode listed was
booted with the firmware set in the Vagrantfile, checked inside the guest
(`/sys/firmware/efi`) and checked again after `vagrant reload`. The arm64
results are from an Apple Silicon Mac with VirtualBox 7.2.22; the amd64
results from an Intel Core i5-1038NG7 Mac (VirtualBox 7.2.22, QEMU 11.0.1)
and a Pop!_OS 22.04 PC (VirtualBox 7.2.24, QEMU 6.2), during the testing for
[PR 11](https://github.com/darkn3rd/hako/pull/11).

## Challenges

### Zero-filling free space does nothing on compressed Btrfs

**Symptom.** On amd64, the VirtualBox build took about an hour (56 minutes
on Linux, 65 on an Intel Mac) against about 8 minutes for the libvirt box,
and `vagrant up` of the VirtualBox box took 6 to 8 minutes. The box file was
1.4 GB, but almost all of that time was Vagrant's `Importing base box` step:
the guest itself booted in under 8 s once it was imported.

**Cause.** The box's VMDK had 63.9 GiB of data in its 64 GiB disk, so every
import copied out the whole disk, and each VM took about 64 GB on the host.
`scripts/cleanup.sh` zero-fills the free space before packaging, because
VirtualBox ignores TRIM on VMDK disks (the libvirt box is trimmed instead,
which QEMU passes on). But Fedora mounts its Btrfs root with
`compress=zstd:1`, so the zeros were compressed as they were written:

- In the box, 512 MB of zeros written to a file took 16 MB on disk.
  `dd` therefore had to write many times the free space before the disk
  was full, which is where the hour went.
- The blocks left behind when the zero file is deleted hold compressed
  data, not zeros, so the export could not skip any of them.

The box file stayed small only because that data compresses well again in
the box's archive.

**Fix.** `cleanup.sh` creates the zero file empty and sets `chattr +C` on
it before `dd` writes to it. On Btrfs, a file without copy-on-write is also
never compressed, so `dd` writes real zeros: in the same test, 512 MB of
zeros took the full 512 MB, uncompressed. The attribute has to be set while
the file is empty; `chattr` fails harmlessly on the ESP (vfat).

With the fix, on the same Linux host (amd64, VirtualBox 7.2.24):

| | Before | After |
|---|---|---|
| VirtualBox build | 56 min | 4 min |
| Data in the box's 64 GiB VMDK | 63.9 GiB | 1.44 GiB |
| Box file | 1.40 GB | 1.04 GB |
| `vagrant up` in `make test` (adds the box) | 356 s | 42 s |
