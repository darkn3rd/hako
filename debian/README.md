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
and 7, and Debian GNU/Hurd is still built as an unofficial port.

That came to a head in 2014, when Debian chose a new default init system.
systemd runs only on Linux, so making it the default raised the question of
what the kFreeBSD and Hurd ports would use, and whether packages could come
to depend on systemd. The Technical Committee chose systemd as the default
for Debian 8 (jessie), and a general resolution that year left packages
free to work with other init systems. The question came back in a 2019
general resolution, which kept systemd as the default while allowing work on
alternatives.

## Challenges

### The cloud image's graphical GRUB hangs BIOS boots under vagrant-qemu

**Symptom.** `make fixtures-test` fails `qemu-bios` with Vagrant's
`Timed out while waiting for the machine to boot`, after Vagrant's 5-minute
boot timeout. The other fixtures, including `qemu-uefi`, `libvirt-bios` and
`virtualbox-bios`, pass.

Seen on a Pop!_OS (Ubuntu) host with vagrant-qemu and KVM.

**Cause.** Debian's cloud image sets `GRUB_TERMINAL_OUTPUT="gfxterm serial"`.
gfxterm is a graphical GRUB screen, and it needs a video adapter. Cloud
images assume a VM that has one, but a headless VM may not: vagrant-qemu
always starts QEMU with `-vga none`. What GRUB does then depends on the
firmware:

- **UEFI:** GRUB finds no display, prints
  `error: no suitable video mode found.`, drops gfxterm and carries on with
  the serial terminal. The VM boots.
- **BIOS (SeaBIOS):** GRUB's video setup resets the VM, with no VGA card or
  VGA BIOS behind it. The VM restarts, GRUB tries again, and it loops, never
  loading the kernel.

libvirt and VirtualBox add a video adapter by default, so their BIOS
fixtures boot.

**BIOS and UEFI video, briefly.** The two firmware types give GRUB graphics
in different ways, which is why the same image fails under one and not the
other:

- **BIOS** is the original PC firmware interface; QEMU's BIOS is
  [SeaBIOS](https://www.seabios.org/). Graphics under BIOS come from a VGA
  BIOS: a ROM on the video card (SeaVGABIOS for QEMU's cards) that answers
  BIOS video calls (`int 10h`, with VESA BIOS Extensions for graphics modes).
  GRUB's BIOS build sets up gfxterm through those calls and the VGA hardware
  itself (the `vbe` and `vga` modules its `grub.cfg` loads in
  `load_video`). With `-vga none` there is no card and no VGA BIOS behind
  those calls, and the VM resets. (Exactly which call trips the reset was
  not traced.)
- **UEFI** replaced BIOS; QEMU's UEFI firmware is
  [OVMF](https://github.com/tianocore/tianocore.github.io/wiki/OVMF), from
  the EDK II project. Under UEFI, the firmware installs a Graphics Output
  Protocol (GOP) for each display adapter it drives, and GRUB's UEFI build
  asks the firmware for one. With no adapter there is none, the lookup simply
  fails, and GRUB reports `no suitable video mode found` and moves on.

Giving the VM a video card avoids the reset, and so does keeping GRUB off
gfxterm.

**Finding it: a reboot loop, not a hang.** From Vagrant it looks like a
hang: vagrant-qemu runs QEMU with no screen (`-display none`), and all it
reports is the timeout. Booting the box's disk directly, with its serial
port logged to a file, shows more. GRUB's terminal includes `serial`, so it
writes there. From `debian/`:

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

QEMU exits within a second, after GRUB clears its screen twice. So the VM
isn't stuck: GRUB resets it, and it boots into GRUB again, in a loop. A
reboot loop and a hang look the same from Vagrant; `-no-reboot` tells them
apart.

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
settings, before it runs `update-grub`. GRUB then never runs its video setup.
The text console works with or without a video adapter, under BIOS and UEFI,
and the serial terminal stays, as in the image. The build stops if
`grub.cfg` doesn't end up with `terminal_output console serial`.
