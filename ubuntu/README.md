# hako/ubuntu-26.04

A Vagrant box built from Ubuntu's official server
[cloud image](https://cloud-images.ubuntu.com/). Build, test and publish it
from this directory; see the root README for
[how it is built](../README.md#building) and
[what it holds](../README.md#what-is-in-the-box).

## Hyper-V

`make build PROVIDERS=hyperv` (amd64) makes a Hyper-V box from the finished
libvirt image; [the root README](../README.md#hyper-v) describes how it is
built and used. Particular to Ubuntu:

- **Build host.** The Ubuntu build is macOS only, and boxes are never
  emulated, so the Hyper-V box needs an Intel Mac.
- **The KVP daemon is packaged per kernel.** `/usr/sbin/hv_kvp_daemon` only
  runs the one for the running kernel. So `scripts/hyperv.sh` installs
  `linux-cloud-tools-$(uname -r)`, plus the metapackage
  `linux-cloud-tools-virtual`, which brings the one for each kernel update.
- **The initramfs is built by dracut,** though the image has the
  `initramfs-tools` commands too. `../scripts/hyperv-guest.sh` therefore looks
  for dracut first.
- **No Docker variant.** `VARIANT=docker` has no Hyper-V box.

Tested on Windows Server 2025 (Core i5-7300U, Vagrant 2.4.9) with a box built
from this directory on Linux, by overriding the Makefile's macOS settings:
`make test` passes, with a boot of 13.5 to 14.3 s on an idle host, and so do
the `hyperv-uefi` and `hyperv-smb` fixtures (2026-12-26). A box built on a
Mac with the kernel fix below hasn't been tested yet.

## Challenges

### The Hyper-V box doesn't boot when the libvirt image is older than Ubuntu's kernel

**Symptom.** The build succeeds, but on Windows `vagrant up` stops after two
minutes:

```
Hyper-V failed to determine your machine's IP address within the
configured timeout.
```

Vagrant goes on to suggest that the VM lacks Hyper-V's integration drivers.
That is misleading here: Linux never got far enough to start anything.

Seen with a box built on an Intel Mac.

**Cause.** Installing `linux-cloud-tools-virtual` also upgrades
`linux-image-virtual` when Ubuntu has a newer kernel. The libvirt image had
`7.0.0-48`, so the Hyper-V build added `7.0.0-56`, and that is the kernel the
box boots. The build ran on `-48`, and
`hyperv-guest.sh` added the Hyper-V drivers only to the initramfs of the
running kernel. The new one had no `hv_storvsc`, so it never found its disk.
The build VM's disk is virtio, so nothing failed there.

**Fix.** `../scripts/hyperv-guest.sh` adds the drivers to the initramfs of
every installed kernel, and checks each one.

Such a box still carries both kernels, and is larger: 864 MB instead of
640 MB. To avoid that, build the libvirt box again first:

```bash
make build PROVIDERS="libvirt hyperv"
```

### Boot time is close to the limit on Hyper-V

**Symptom.** Every other check passes, but `make test PROVIDERS=hyperv` ends
with:

```
FAIL: boot took 24.1s, over 15s
```

**Cause.** The host was busy. With nothing else running, the same machine
boots the box in 13.5 to 14.3 s, which leaves little room under the 15 s limit.
Runs alongside builds or other VMs took 15.5 to 26.9 s.

**Fix.** Test one box at a time on an idle host. `MAX_BOOT=30` allows for a
slower one.

### The build fails in `kernel.sh` after the reboot

**Symptom.** Now and then, `make build` loses its connection to the VM while
`scripts/kernel.sh` runs. This is the libvirt build, which the other boxes
start from; it came up while building the Hyper-V box.

**Cause.** The build reboots into the upgraded kernel through a systemd timer,
and Packer waits 45 s before it goes on. By default systemd may fire a timer
up to a minute late, so the reboot could come after the wait and cut off
`kernel.sh`.

**Fix.** `packer/build.pkr.hcl` sets `AccuracySec=1s` on the timer, so it
fires on time.
