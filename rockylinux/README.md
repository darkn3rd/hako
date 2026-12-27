# hako/rockylinux-10

A Vagrant box built from Rocky Linux's official GenericCloud Base image.
Build, test and publish it from this directory; see the
[root README](../README.md#rocky-linux) for how it is built and what it holds.

## About Rocky Linux

Rocky Linux aims to be exactly like Red Hat Enterprise Linux (RHEL), known as
"bug-for-bug" compatibility: it should behave as RHEL does, bugs included. What
you build and test on Rocky should carry over to RHEL.

## Tested

| Host | Arch | Provider | Boot modes | `make test` | Fixtures |
|---|---|---|---|---|---|
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | passes, boot 6.2 s | `qemu-uefi` passes (6.0 s) |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | passes, boot 8.2 s | `virtualbox-uefi` passes (8.2 s) |
| macOS, Intel | amd64 | vagrant-qemu | BIOS, UEFI | passes | `qemu-bios`, `qemu-uefi` pass |
| macOS, Intel | amd64 | VirtualBox | BIOS, UEFI | passes | `virtualbox-bios`, `virtualbox-uefi` pass |
| Linux | amd64, arm64 | vagrant-libvirt | — | not tested | not tested |
| Windows Server 2025 | amd64 | Hyper-V | UEFI | passes, boot 13.2 s | `hyperv-uefi`, `hyperv-smb` pass |

`make test` includes Docker and fails a boot slower than 15 s (`MAX_BOOT`).
The arm64 results are from an M1 Max with VirtualBox 7.2.22 and QEMU 11.1.3,
at commit b09cada (2026-12-08). The amd64 results are from an Intel Core
i5-1038NG7 with VirtualBox 7.2.22, during the testing for
[PR 8](https://github.com/darkn3rd/hako/pull/8), which records no boot times.
The Hyper-V results are from Windows Server 2025 on a Core i5-7300U with
Vagrant 2.4.9 (2026-12-26).

## Hyper-V

`make build PROVIDERS=hyperv` (amd64) makes a Hyper-V box from the finished
libvirt image; [the root README](../README.md#hyper-v) describes how it is
built and used. Particular to Rocky Linux:

- **The Windows host needs a Haswell or newer CPU** (AVX2): Rocky 10's amd64
  build is x86-64-v3, and Hyper-V runs the guest on the host's own CPU.
- **The guest daemons need no `systemctl enable`.** `hypervkvpd` and
  `hypervvssd` have no `[Install]` section: udev rules start them when
  Hyper-V's devices appear. So they don't run in the build VM, and only a test
  on Hyper-V shows that they work.
- **The initramfs is built by dracut.** `../scripts/hyperv-guest.sh` lists the
  Hyper-V drivers in `/etc/dracut.conf.d/90-hako-hyperv.conf`, so kernel
  updates keep them.

## Challenges

### Boot time is close to the limit on Hyper-V

**Symptom.** Every other check passes, but `make test PROVIDERS=hyperv` ends
with:

```
FAIL: boot took 16.7s, over 15s
```

**Cause.** The host was also building other boxes. On an idle host the same
box boots in 13.2 to 13.4 s, which leaves little room under the 15 s limit.

**Fix.** Test one box at a time on an idle host. `MAX_BOOT=30` allows for a
slower one.

### QEMU crashes when Packer connects over VNC on an Intel Mac

**Symptom.** About 10 seconds after starting the VM, `make build` fails with:

```
Error handshaking with VNC: read tcp 127.0.0.1:...->127.0.0.1:59..:
  read: connection reset by peer
```

**Cause.** The VNC error is only the visible part: QEMU itself aborted. The
VNC connection made it redraw the emulated VGA screen, and an assertion failed
in its HVF memory protection code (`do_hv_vm_protect`). Seen with QEMU 11.0.1
on an Intel Mac. macOS saves the crash report in
`~/Library/Logs/DiagnosticReports/qemu-system-x86_64-*.ips`.

**Fix.** The build has no `boot_command`, so it needs no VNC at all.
`packer/qemu.pkr.hcl` turns it off in two places:

- `disable_vnc = true` stops Packer from connecting. On its own it is not
  enough: the QEMU plugin (1.1.8) still passes QEMU `-vnc <addr>:<n>`, so
  QEMU opens a VNC port that any viewer can connect to.
- `qemuargs = [["-vnc", "none"]]` replaces that argument, so QEMU opens no
  VNC port.

**Ignore the `vnc://` address.** Packer still prints
`connect via VNC without a password to vnc://127.0.0.1:59..`, because it
prints that for every headless build. Nothing listens there.

### The VM never reaches SSH on an Intel Mac with AVX-512

**Symptom.** `make build` waits 10 minutes, then fails with
`Timeout waiting for SSH.` Packer shows nothing from the guest, but its serial
console shows a kernel panic less than 2 seconds into boot:

```
Oops: invalid opcode: 0000 [#1] SMP PTI
RIP: 0010:chacha_8block_xor_avx512vl+0x6e/0x6a0
...
Kernel panic - not syncing: Fatal exception
```

Seen on an Intel Core i5-1038NG7 (Ice Lake) with QEMU 11.0.1 and HVF, guest
kernel `6.12.0-264.16.1.el10_3`.

**Cause.** With `-cpu host`, HVF tells the guest the CPU has AVX-512 but does
not enable the register state those instructions need. The kernel trusts the
CPU flags, runs an AVX-512 instruction and panics.

**Fix.** Use a CPU model without AVX-512, `Skylake-Client`, which still meets
Rocky 10's x86-64-v3 requirement:

- `packer/variables.pkr.hcl` selects it for amd64 builds under HVF.
- `vagrantfiles/box.rb`, embedded in the box, selects it for vagrant-qemu on
  an Intel Mac.

Linux with KVM keeps `host`. A Vagrantfile that sets `qe.cpu = "host"` on an
affected Mac overrides the box and brings the panic back.

### Boot takes 15 s longer on a Linux host with vagrant-libvirt

**Symptom.** Every other check passes, but `make test` ends with:

```
FAIL: boot took 24.9s, over 15s
```

`systemd-analyze blame` in the guest shows two units each taking 15 seconds:

```
15.061s rsyslog.service
15.055s cockpit-issue.service
```

Seen on a Pop!_OS (Ubuntu) host with vagrant-libvirt. The same box passes on
an Intel Mac with vagrant-qemu.

**Cause.** Both services look up the box's own hostname, `hako`, when they
start, and that lookup takes 15 seconds. `/etc/hosts` has no entry for
`hako`, and `nsswitch.conf` lists `hosts: files dns myhostname`, so the
lookup goes to DNS before `myhostname` can answer it locally.

On vagrant-libvirt, the guest's DNS server is libvirt's dnsmasq
(`192.168.121.1`). dnsmasq also hands out the guest's IP address, so it
answers the IPv4 query for `hako` at once. It has no IPv6 address for `hako`,
though, and the IPv6 query goes unanswered until it times out. The host's own
resolver isn't the slow part: it fails `hako` immediately with SERVFAIL. Most
likely dnsmasq doesn't pass that SERVFAIL on to the guest, so the guest waits
out its full timeout.

On a Mac, vagrant-qemu uses QEMU's user-mode network. Its DNS forwarder
(`10.0.2.3`) knows no guest names and passes every query to macOS, which
quickly answers "no such name" for both queries. The guest then falls through
to `myhostname`, so nothing waits.

**Fix.** `scripts/base.sh` adds the hostname to `/etc/hosts` at build time:

```
127.0.1.1   hako
::1         hako
```

The lookup never reaches DNS. On the Linux host, boot went from 27.0 s to
8.3 s. A Vagrantfile that sets `config.vm.hostname` gets its own entry from
Vagrant.

### The cloud image's graphical GRUB hangs BIOS boots under vagrant-qemu

**Symptom.** `make fixtures-test` fails `qemu-bios` with Vagrant's
`Timed out while waiting for the machine to boot`. The other fixtures,
including `qemu-uefi` and `libvirt-bios`, pass. The guest's serial console
stays empty: no kernel messages at all.

Seen on a Pop!_OS (Ubuntu) host with vagrant-qemu 0.8.0 and KVM.

**Cause.** Rocky's cloud image sets `GRUB_TERMINAL_OUTPUT="gfxterm"`, a
graphical GRUB screen that needs a video adapter. vagrant-qemu always starts
QEMU with `-vga none`. What GRUB does then depends on the firmware:

- **UEFI:** GRUB finds no display, reports that no video mode is available,
  drops gfxterm and carries on. The VM boots.
- **BIOS (SeaBIOS):** GRUB's video setup resets the VM, with no VGA card or
  VGA BIOS behind it. The VM restarts, GRUB tries again, and it loops, never
  loading the kernel.

libvirt adds a video adapter by default, so `libvirt-bios` boots.

**BIOS and UEFI video, briefly.** The two firmware types give GRUB graphics
in different ways, which is why the same image fails under one and not the
other:

- **BIOS** is the original PC firmware interface; QEMU's BIOS is
  [SeaBIOS](https://www.seabios.org/). Graphics under BIOS come from a VGA
  BIOS: a ROM on the video card (SeaVGABIOS for QEMU's cards) that answers
  BIOS video calls (`int 10h`, with VESA BIOS Extensions for graphics modes).
  GRUB's BIOS build sets up gfxterm through those calls and the VGA hardware
  itself. With `-vga none` there is no card and no VGA BIOS behind those
  calls, and the VM resets. (Exactly which call trips the reset was not
  traced.)
- **UEFI** replaced BIOS; QEMU's UEFI firmware is
  [OVMF](https://github.com/tianocore/tianocore.github.io/wiki/OVMF), from
  the EDK II project. Under UEFI, the firmware installs a Graphics Output
  Protocol (GOP) for each display adapter it drives, and GRUB's UEFI build
  asks the firmware for one. With no adapter there is none, the lookup simply
  fails, and GRUB moves on.

Giving the VM a video card avoids the reset, and so does keeping GRUB off
gfxterm.

**Finding it: a reboot loop, not a hang.** From Vagrant it looks like a
hang: vagrant-qemu runs QEMU with no screen (`-display none`), and all it
reports is the timeout. Booting the box's disk directly under SeaBIOS, with
`-vga none` and the serial port logged to a file, shows nothing either:
gfxterm alone writes nothing to serial, and GRUB never gets as far as the
kernel, which would. From `rockylinux/`:

```bash
timeout 30 qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1536 -snapshot -drive file=output-libvirt/hako-rockylinux-10-amd64.qcow2,if=virtio -vga none -display none -serial file:serial.log
```

(`-snapshot` leaves the image unchanged.) Adding `-no-reboot` makes QEMU
exit when the guest resets instead of restarting it:

```bash
timeout 30 qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 1536 -snapshot -no-reboot -drive file=output-libvirt/hako-rockylinux-10-amd64.qcow2,if=virtio -vga none -display none -serial file:serial.log
```

With the image's `gfxterm`, the first runs silently until `timeout` stops
it; the second exits after a second. So the VM isn't stuck: GRUB resets it,
and it boots into GRUB again, in a loop. A reboot loop and a hang look the
same from Vagrant; `-no-reboot` tells them apart. With `-vga std` it boots
normally, and with GRUB set to `console` (or `serial console`) it boots with
`-vga none` too.

The Debian box, whose image sets `gfxterm serial`, had the same problem. Its
serial output shows GRUB clearing its screen over and over under SeaBIOS,
and under OVMF `error: no suitable video mode found.` followed by a normal
boot.

**Fix.** `scripts/base.sh` sets `GRUB_TERMINAL_OUTPUT="console"` before it
runs `grub2-mkconfig`, so GRUB never runs its video setup. The text console works with or without a video
adapter, under BIOS and UEFI, and needs no serial port (VirtualBox has none
by default). The build stops if the image's `/etc/default/grub` no longer
has the line to change.
