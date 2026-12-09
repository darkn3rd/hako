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
gfxterm is a graphical GRUB screen, and it needs a video adapter to draw on.
Cloud images assume a VM that has one, but a headless VM may not: vagrant-qemu
always starts QEMU with `-vga none`. Under UEFI that is fine, because the
firmware provides a display. Under BIOS (SeaBIOS) there is nothing, and GRUB
never loads the kernel. libvirt and VirtualBox add a video adapter by
default, so their BIOS fixtures boot.

Booting the box's disk directly under SeaBIOS shows it. With `-vga none`,
the serial port gets only GRUB clearing its screen, over and over, and never
`Loading Linux`. With `-vga std`, it boots normally. With GRUB set to
`console serial`, it boots with `-vga none` too, to the login prompt.

The Rocky Linux box had the same problem: its cloud image sets `gfxterm`
alone.

**Fix.** `scripts/base.sh` adds `GRUB_TERMINAL_OUTPUT="console serial"` to
`/etc/default/grub.d/99-hako.cfg`, which sorts after the image's own
settings, before it runs `update-grub`. The text console works with or
without a video adapter, under BIOS and UEFI, and the serial terminal stays,
as in the image. The build stops if `grub.cfg` doesn't end up with
`terminal_output console serial`.
