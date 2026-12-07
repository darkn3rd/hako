# hako/rockylinux-10

A Vagrant box built from Rocky Linux's official GenericCloud Base image.
Build, test and publish it from this directory; see the
[root README](../README.md#rocky-linux) for how it is built and what it holds.

## About Rocky Linux

Rocky Linux aims to be exactly like Red Hat Enterprise Linux (RHEL), known as
"bug-for-bug" compatibility: it should behave as RHEL does, bugs included. What
you build and test on Rocky should carry over to RHEL.

## Challenges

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

**Fix.** `packer/qemu.pkr.hcl` sets `disable_vnc = true`. The build has no
`boot_command`, so Packer has nothing to type over VNC.

**Don't watch the build over VNC.** The setting only stops Packer from
connecting: QEMU still opens the VNC port, and Packer still prints its
`vnc://` address. A viewer that connects there is likely to crash QEMU the
same way.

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
