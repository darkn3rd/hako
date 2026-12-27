# hako/debian-13

A Vagrant box built from [Debian](https://www.debian.org/)'s official
"generic" [cloud image](https://cloud.debian.org/images/cloud/). Build, test
and publish it from this directory; see the
[root README](../README.md#debian) for how it is built and what it holds.

## About Debian

Debian is one of the oldest Linux distributions still active, started by
Ian Murdock in 1993 and run by volunteers under its
[Social Contract](https://www.debian.org/social_contract). Many other
distributions build on it, Ubuntu among them.

Debian calls itself "the universal operating system", and it was never tied
to one kernel: Linux is the main one, but not the only one. Debian
GNU/kFreeBSD (the FreeBSD kernel) shipped as a technology preview in Debian 6
and became an official release port in Debian 7. Debian GNU/Hurd is still
maintained outside Debian's official releases.
[Debian kFreeBSD FAQ](https://wiki.debian.org/Debian_GNU/kFreeBSD_FAQ) ·
[Debian GNU/Hurd releases](https://www.debian.org/ports/hurd/hurd-news)

That came to a head in 2014, when Debian chose a new default init system.
systemd runs only on Linux, so making it the default raised the question of
what the kFreeBSD and Hurd ports would use, and whether packages could come
to depend on systemd. The Technical Committee chose systemd as the default
for Debian 8 (jessie). Later that year, a project-wide vote concluded that
a general resolution on package coupling was unnecessary. A 2019 general
resolution reaffirmed systemd as the default and supported work on alternatives.
[2014 vote](https://www.debian.org/vote/2014/vote_003) ·
[2019 resolution](https://www.debian.org/vote/2019/vote_002.en.html)

## Hyper-V

`make build PROVIDERS=hyperv` (amd64) makes a Hyper-V box from the finished
libvirt image; [the root README](../README.md#hyper-v) describes how it is
built and used. Debian needed the least work of the five distros with one:

- **One package has the guest daemons.** `hyperv-daemons` isn't tied to a
  kernel version, unlike Ubuntu's. `scripts/hyperv.sh` installs it and
  enables `hv-kvp-daemon.service`, which tells Hyper-V the VM's address.
- **The initramfs is built by `initramfs-tools`,** not dracut as in the other
  four. `../scripts/hyperv-guest.sh` lists the Hyper-V drivers in
  `/etc/initramfs-tools/modules`, so kernel updates keep them.

Tested on Windows Server 2025 (Core i5-7300U, Vagrant 2.4.9), with boxes built
on Linux and on an Intel Mac: `make test` passes, with a boot of about 7 s on
an idle host. The `hyperv-uefi` and `hyperv-smb` fixtures pass with the
Linux-built box (2026-12-26).

SSH stalled after `vagrant reload` in one of eight tries. That is Windows
routing, not the box; Gentoo's README has
[the details](../gentoo/README.md#hyper-v-challenges).

## Challenges

### The cloud image reboots in GRUB under vagrant-qemu with BIOS

**Symptom.** In the original fixture run on Pop!_OS with vagrant-qemu and
KVM, `qemu-bios` failed with `Timed out while waiting for the machine to boot`
after Vagrant's default five-minute boot timeout. The other fixtures,
including `qemu-uefi`, `libvirt-bios` and `virtualbox-bios`, passed in that
test setup. [Vagrant boot timeout](https://developer.hashicorp.com/vagrant/docs/vagrantfile/machine_settings)

**Diagnosis.** The Debian cloud image used in testing sets
`GRUB_TERMINAL_OUTPUT="gfxterm serial"`. The graphical GRUB terminal,
`gfxterm`, needs a usable graphics mode. By default vagrant-qemu passes
`-vga none` and `-display none` to QEMU.
[vagrant-qemu defaults](https://github.com/ppggff/vagrant-qemu)

The same image behaved differently in the two firmware configurations used
for testing.

- **UEFI:** GRUB finds no display, prints
  `error: no suitable video mode found.`, drops gfxterm and carries on with
  the serial terminal. The VM boots.
- **BIOS (SeaBIOS):** The VM repeatedly reset during GRUB startup, before
  it reached the kernel. Enabling VGA or switching to `console serial`
  let the boot complete. The exact reset trigger is unknown.

The libvirt and VirtualBox BIOS configurations used in the fixture run
included video adapters and booted successfully.

**BIOS and UEFI video, briefly.** The two firmware types give GRUB graphics
in different ways, which is why the same image fails under one and not the
other:

- **BIOS** is the original PC firmware interface; QEMU's BIOS is
  [SeaBIOS](https://www.seabios.org/). Graphics under BIOS come from a VGA
  BIOS: a ROM on the video card (SeaVGABIOS for QEMU's cards) that answers
  BIOS video calls (`int 10h`, with VESA BIOS Extensions for graphics modes).
  GRUB's BIOS build sets up gfxterm through those calls and the VGA hardware
  itself (the `vbe` and `vga` modules its `grub.cfg` loads in
  `load_video`). With `-vga none`, the test VM had no VGA adapter or
  associated VGA BIOS.
- **UEFI** replaced BIOS; QEMU's UEFI firmware is
  [OVMF](https://github.com/tianocore/tianocore.github.io/wiki/OVMF), from
  the EDK II project. Under UEFI, the firmware installs a Graphics Output
  Protocol (GOP) for each display adapter it drives, and GRUB's UEFI build
  looks for a usable graphics mode. In the tested OVMF configuration,
  GRUB reported `no suitable video mode found` and continued on serial.

**Diagnosing the reboot loop.** Vagrant reported a timeout. The direct
QEMU commands below capture GRUB's serial output. Run them from `debian/`
on a Linux x86-64 host with KVM, using the amd64 image built before the
GRUB fix.

```bash
timeout 30 qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1024 -snapshot -drive file=output-libvirt/hako-debian-13-amd64.qcow2,if=virtio -vga none -display none -serial file:serial.log
```

(`-snapshot` leaves the image unchanged.) `serial.log` holds nothing but
GRUB clearing its screen (`ESC[H ESC[J`), over and over: GRUB is starting
again and again, never reaching `Loading Linux`. Adding `-no-reboot` makes
QEMU exit when the guest resets instead of restarting it:

```bash
timeout 30 qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1024 -snapshot -no-reboot -drive file=output-libvirt/hako-debian-13-amd64.qcow2,if=virtio -vga none -display none -serial file:serial.log
```

In this run, QEMU exited within a second after GRUB cleared its screen
twice. Together with the repeated GRUB output in the first run, this shows
that the VM was resetting during GRUB startup.
[QEMU command-line options](https://www.qemu.org/docs/master/system/invocation.html)

Changing one thing at a time then narrows it down, all with `-vga none` and
the serial log:

| Firmware, GRUB terminal | Result |
|---|---|
| SeaBIOS, `gfxterm serial` | GRUB clears its screen over and over, never `Loading Linux`. With `-no-reboot`, QEMU exits within a second: the guest reset. |
| OVMF (UEFI), `gfxterm serial` | `error: no suitable video mode found.`, then `Loading Linux`, then the login prompt |
| SeaBIOS, `console serial` | `Loading Linux`, then the login prompt |

With `-vga std` instead of `-vga none`, the `gfxterm` image boots under
SeaBIOS too.

The Rocky Linux box had the same problem: its cloud image sets `gfxterm`
alone.

**Fix.** `scripts/base.sh` adds `GRUB_TERMINAL_OUTPUT="console serial"` to
`/etc/default/grub.d/99-hako.cfg`, which sorts after the image's own
settings, before it runs `update-grub`. GRUB no longer initializes
`gfxterm` for terminal output, and serial output stays enabled. The build stops if
`grub.cfg` doesn't end up with `terminal_output console serial`.
