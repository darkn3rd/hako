# hako/gentoo

`hako/gentoo` is a Vagrant box built from Gentoo's official cloud-init disk
image (`di-<arch>-cloudinit-<timestamp>.qcow2`, rebuilt weekly by Gentoo
release engineering: systemd profile, dist-kernel, XFS root, GRUB,
cloud-init). Build, test and publish it from this directory; see the
[root README](../README.md) for what all hako boxes share.

| Host | Arch | Provider | Boot modes | Status |
|---|---|---|---|---|
| Linux (x86) | amd64 | vagrant-libvirt | BIOS (default), UEFI | `make test` and both libvirt fixtures pass |
| Linux (x86) | amd64 | vagrant-qemu | BIOS (default), UEFI | both qemu fixtures pass |
| macOS, Intel | amd64 | vagrant-qemu | BIOS (default), UEFI | both qemu fixtures passed, before the GRUB text-terminal change (not rerun since) |
| macOS, Apple Silicon | arm64 | vagrant-qemu | UEFI | `make test` and the `qemu-uefi` fixture pass |
| Linux (Arm) | arm64 | vagrant-libvirt | UEFI | not tested |
| macOS, Apple Silicon | arm64 | VirtualBox | UEFI | `make test` and the `virtualbox-uefi` fixture pass |
| Linux (x86) | amd64 | VirtualBox | UEFI (default), BIOS | `make test` and both VirtualBox fixtures pass |

The box is published to the [`gentoo.json`](../gentoo.json) catalog, with a
libvirt and a VirtualBox box (see [VirtualBox](#virtualbox)) for each
architecture; [Using the box](#using-the-box) shows how to point Vagrant at
it, or at a box you built yourself.

## Boot modes: BIOS and UEFI

**The amd64 box is hybrid.** It boots with BIOS or UEFI, whichever the
provider gives it:

- Gentoo's image is UEFI only: a GPT disk with an EFI system partition
  (mounted at `/boot`) and GRUB for UEFI, including the removable-media
  loader `EFI/BOOT/BOOTX64.EFI`, so it boots from empty firmware variables.
- The build adds a 1 MiB GRUB BIOS boot partition in the free gap before the
  ESP, and installs GRUB for BIOS (`i386-pc`) there and in the disk's first
  sector.
- Both GRUBs read the same `/boot/grub/grub.cfg`, so the menu, kernel and
  initramfs are identical in either mode.

**What each provider boots by default:**

| Guest | vagrant-libvirt | vagrant-qemu | VirtualBox |
|---|---|---|---|
| amd64 (Intel/AMD host) | BIOS (SeaBIOS): no firmware is set unless you set `loader` | BIOS (SeaBIOS): the plugin has no firmware setting for x86_64 | UEFI: the box ships set to UEFI |
| arm64 (Arm host) | UEFI is the only mode, but you have to set `loader` yourself (see [Linux, arm64](#linux-arm64)) | UEFI: the plugin attaches the edk2 firmware itself | UEFI, the only mode |

So on amd64 the libvirt box needs no settings at all and boots with BIOS; to
boot with UEFI, configure the provider as shown below. The VirtualBox box
boots with UEFI, and with BIOS after `--firmware bios` (see
[VirtualBox, any host](#virtualbox-any-host)). arm64 has no BIOS; every
arm64 VM boots with UEFI.

To see which mode a VM booted in:

```bash
vagrant ssh -c 'test -d /sys/firmware/efi && echo uefi || echo bios'
```

## Using the box

From the published catalog:

```ruby
config.vm.box     = "hako/gentoo"
config.vm.box_url = "https://darkn3rd.github.io/hako/gentoo.json"
```

Or build it yourself (`make`) and point at the local catalog that `make test`
writes instead:

```ruby
config.vm.box     = "hako/gentoo"
config.vm.box_url = "file:///path/to/hako/gentoo/boxes/gentoo.local.json"
```

Vagrant picks the box for the host's architecture (see
[Architecture](../README.md#architecture)). Each example below is a whole
Vagrantfile minus those two lines. `make fixtures` writes them for this
machine, and `make fixtures-test` boots each one (see
[Testing example Vagrantfiles](../README.md#testing-example-vagrantfiles)).

### Linux, amd64

**vagrant-libvirt, BIOS** (the default; nothing to set):

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"

  config.vm.provider :libvirt do |libvirt|
    libvirt.memory = 2048
    libvirt.cpus   = 2
  end
end
```

```bash
vagrant up --provider libvirt
```

**vagrant-libvirt, UEFI:**

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"

  config.vm.provider :libvirt do |libvirt|
    libvirt.memory       = 2048
    libvirt.cpus         = 2
    libvirt.machine_type = "q35"
    libvirt.loader       = "/usr/share/OVMF/OVMF_CODE_4M.fd"
    libvirt.nvram        = "/var/lib/libvirt/qemu/nvram/hako-gentoo_VARS.fd"
  end
end
```

- `loader` is the read-only firmware code. That path is Debian/Ubuntu's
  (`apt install ovmf`); on Arch it is `/usr/share/edk2/x64/OVMF_CODE.4m.fd`,
  on Fedora `/usr/share/edk2/ovmf/OVMF_CODE.fd`.
- `nvram` is this VM's own writable copy of the UEFI variables, **not** the
  template in `/usr/share/OVMF`. Pointing it at the template either fails
  (QEMU can't write it) or makes every VM share one variable store. Use one
  path per VM. When the file doesn't exist, libvirt creates it from the
  template that matches `loader` (found through the firmware descriptors in
  `/usr/share/qemu/firmware`). vagrant-libvirt keeps the file on
  `vagrant destroy`.
- The CODE and VARS files must come from the same set (both `_4M`, or both
  without).

**vagrant-qemu** works on Linux too (`vagrant plugin install vagrant-qemu`),
with the same Vagrantfiles as on an Intel Mac below and the Linux firmware
paths.

### macOS, Intel

vagrant-qemu (`vagrant plugin install vagrant-qemu`), with QEMU from
Homebrew.

**vagrant-qemu, BIOS** (the default; nothing to set):

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"
  config.vm.provider "qemu" do |qe|
    qe.ssh_auto_correct = true
  end
end
```

```bash
vagrant up --provider qemu
```

**vagrant-qemu, UEFI:** the plugin has no firmware setting for x86_64
guests, but `extra_qemu_args` (added after the plugin's own arguments) can
attach the UEFI firmware. Give each VM its own copy of the variables file:

```ruby
require "fileutils"

# Intel Mac (Homebrew QEMU):
code = "/usr/local/share/qemu/edk2-x86_64-code.fd"
vars = "/usr/local/share/qemu/edk2-i386-vars.fd"
# Linux (Debian/Ubuntu):
# code = "/usr/share/OVMF/OVMF_CODE_4M.fd"
# vars = "/usr/share/OVMF/OVMF_VARS_4M.fd"

vm_vars = File.join(__dir__, ".vagrant", "uefi-vars.fd")
unless File.exist?(vm_vars)
  FileUtils.mkdir_p(File.dirname(vm_vars))
  FileUtils.cp(vars, vm_vars)
end

Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"

  config.vm.provider "qemu" do |qe|
    qe.ssh_auto_correct = true
    qe.extra_qemu_args = [
      "-drive", "if=pflash,format=raw,unit=0,readonly=on,file=#{code}",
      "-drive", "if=pflash,format=raw,unit=1,file=#{vm_vars}",
    ]
  end
end
```

- The default x86_64 machine type is already `q35`, which UEFI needs. If you
  set `qe.machine` yourself, keep the accelerator: `"q35,accel=hvf"` on a
  Mac, `"q35,accel=kvm"` on Linux.
- **CPU model.** Under HVF, vagrant-qemu's default `-cpu host` passes the
  CPU's AVX-512 feature bits to the guest without enabling the AVX-512
  register state, and Gentoo's kernel panics at boot with an invalid opcode
  (in `chacha_8block_xor_avx512vl`). The box's own Vagrantfile
  (`vagrantfiles/box.rb`) sets `qe.cpu = "Skylake-Client"` on an Intel Mac,
  so nothing is needed in yours; if you set `qe.cpu`, choose a model without
  AVX-512. Linux with KVM handles `host` correctly.

### macOS, Apple Silicon

vagrant-qemu, with QEMU from Homebrew. The arm64 box boots with UEFI, and
vagrant-qemu attaches the firmware (`edk2-aarch64-code.fd`) itself, so there
is nothing to configure:

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"
  config.vm.provider "qemu" do |qe|
    qe.ssh_auto_correct = true
  end
end
```

```bash
vagrant up --provider qemu
```

### Linux, arm64

Not tested yet, and `make fixtures` has no arm64 libvirt fixture. arm64 VMs
need UEFI firmware, and vagrant-libvirt only adds it when `loader` is set, so
point it at the distro's AAVMF/edk2 files (Debian/Ubuntu shown; the
`machine_type` default on arm64 is `virt`):

```ruby
config.vm.provider :libvirt do |libvirt|
  libvirt.loader = "/usr/share/AAVMF/AAVMF_CODE.fd"
  libvirt.nvram  = "/var/lib/libvirt/qemu/nvram/hako-gentoo_VARS.fd"
end
```

### VirtualBox, any host

The box ships set to UEFI, and `/vagrant` is a vboxsf shared folder by
default (the Guest Additions are in the box):

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"
  config.vm.provider "virtualbox" do |vb|
    vb.memory = 2048
    vb.cpus   = 2
  end
end
```

```bash
vagrant up --provider virtualbox
```

On amd64 the disk also boots with BIOS:

```ruby
config.vm.provider "virtualbox" do |vb|
  vb.customize ["modifyvm", :id, "--firmware", "bios"]
end
```

## What is different in this box

Compared with the Ubuntu box:

- **arm64 and amd64**, one box name. Each is built natively (never
  emulated); the Makefile picks the architecture from `uname -m`.
- **No OS version.** Gentoo is a rolling release: the box is `hako/gentoo`,
  the date version is the snapshot, and release tags are `gentoo-v<version>`.
  The image's file name carries its build timestamp, so `make build` looks up
  the latest one (`scripts/cloud-image.sh`, from
  `latest-di-<arch>-cloudinit.txt` and the image's `.sha256`). Pin one with
  `CLOUD_IMAGE_URL=... CLOUD_IMAGE_CHECKSUM=sha256:...`. The box records the
  image it came from in `/etc/hako-release`.
- **Packages are not upgraded at build time.** The image is at most a week
  old, and an `@world` update would compile from source, the kernel included,
  turning a minutes-long build into hours.
- **Binary packages by default.** The image already lists Gentoo's binhost
  (signatures verified); the box adds `FEATURES="getbinpkg"` to `make.conf`,
  so `emerge` installs prebuilt packages where they match instead of
  compiling.
- **No ebuild repository in the box** (the image ships none either). Fetch
  one before the first `emerge`:

  ```bash
  sudo emerge-webrsync
  ```

- **No linux-firmware.** A VM loads no hardware firmware, and the package is
  about 640 MB; removing it takes the box from 1.1 GB to 0.8 GB. It is also
  removed from `@world`, so updates don't bring it back. `grub.cfg` is
  written after it is gone (the package's `/boot/amd-uc.img` would otherwise
  be listed as an initrd and, once deleted, stop the initramfs from loading).
- **GRUB:** no menu wait (timeout 0) and text terminals only (serial and the
  firmware console, no `gfxterm`). The image's graphical terminal sends a
  BIOS boot with no video device, as vagrant-qemu runs QEMU (`-vga none`),
  into a reboot loop right after "Loading Linux".
- **Networking** is one systemd-networkd file,
  `/etc/systemd/network/99-hako-ethernet.network` (DHCP on any `e*` NIC), as
  in the Arch Linux box.
- **cloud-init stays off without a seed.** Gentoo's cloud-init enables itself
  when no datasource is found, then fails four units and writes a network
  file on every plain `vagrant up`. `/etc/cloud/ds-identify.cfg` sets
  `notfound=disabled`; a VM with a NoCloud seed still runs cloud-init.
- **sshd** is enabled as a unit (the image only starts it from cloud-init).
- **Docker-ready**, as every hako box: `make test` checks the kernel and
  modules, then installs `app-containers/docker` in the test VM from the
  binhost (nothing is compiled) and runs containers.

Measured: Apple Silicon (arm64, vagrant-qemu) boot ~8 s, `vagrant up` ~20 s;
x86 Linux (amd64, vagrant-libvirt, BIOS) boot ~8 s, `vagrant up` ~31 s. The
box is about 0.8 GB. The VirtualBox box: Apple Silicon (arm64) boot ~5 s,
`vagrant up` ~31 s; x86 Linux (amd64, UEFI) boot ~8 s, `vagrant up` ~49 s. It
is about 1.1 GB.

## Hyper-V

`make build PROVIDERS=hyperv` (amd64) makes a Hyper-V box from the finished
libvirt image, or on Windows from the cloud image itself;
[the main README](../README.md#hyper-v) describes how it is built and used. Three things are particular to Gentoo:

- **The kernel stays.** `gentoo-kernel` already has the Hyper-V drivers and
  `cifs` as modules, so unlike the VirtualBox box this one needs no other
  kernel.
- **The guest daemons are built from source.** Portage has no package for
  them. `scripts/hyperv.sh` takes them from `tools/hv` in
  `sys-kernel/gentoo-sources`, which Portage downloads, verifies and unpacks
  without installing, and adds systemd units and a udev rule
  (`files/hyperv/`). Portage doesn't track them, so updates don't touch them.
- **`cifs-utils` is built without `acl` and `ads`**
  (`/etc/portage/package.use/hako-hyperv`). Those flags are on by default and
  need Samba, which would be compiled, and Kerberos; mounting shares doesn't.

Tested on Windows Server 2025 (Core i5-7300U, Vagrant 2.4.9), with boxes built
on Linux and on an Intel Mac: `make test` passes, with a boot of about 8 s on
an idle host. The `hyperv-uefi` and `hyperv-smb` fixtures pass with the
Linux-built box (2026-12-26).

Built on that same Windows machine too, from MSYS2 and from Cygwin: `make build
test` passes in both, in about 15 minutes, on an internal switch with NAT
(2026-12-29).

### Hyper-V challenges

- **Installing `cifs-utils` compiled all of Samba.** Its `acl` flag needs
  Samba, and Gentoo's binhost has none for this profile. Turning off `acl`
  and `ads` avoids it. The setting stays in the box, or the next `cifs-utils`
  update there would compile Samba.
- **Build tools stayed in the box.** Building `cifs-utils` also installs what
  its man pages need (docutils and its dependencies). `scripts/hyperv.sh`
  compares the installed packages before and after, and removes the new ones
  that nothing needs any more. It skips that when the list is empty, because
  `emerge --depclean` without a package name cleans the whole system.
- **Secure Boot has to be off.** Gentoo's boot loader and kernel aren't
  signed. All the Hyper-V boxes share one VM configuration, so it is off in
  the other four too.
- **SSH stalled after `vagrant reload`,** for about 45 s, though the VM was up,
  and `make test` failed on it. It looked like a fault in this box, since it
  happened here most often, but it is Windows routing: Vagrant tries the VM's
  last address while the VM still boots. When looking that address up fails,
  Windows sends its traffic through the default route for a while, so
  connections time out. It could be reproduced with an address that no VM was
  using, and Debian's box hit it once in eight reloads. The tests now wait up
  to 3 minutes for SSH after a reload. By hand, run the command again.

## WSL2

`make build PROVIDERS=wsl2` makes a WSL2 box, and the plain `.wsl` image in
`output-wsl2/`. Microsoft's list of WSL distributions has no Gentoo.
[The main README](../README.md#wsl2) describes the format and how it is used.
What is particular to Gentoo:

- **It starts from the stage3 tarball** (`stage3-<arch>-systemd`), not from
  the disk image: a stage3 is a root filesystem without a kernel, which is
  what WSL wants. `scripts/stage3.sh` finds the latest one. Pin one with
  `STAGE3_URL=... STAGE3_CHECKSUM=sha256:...`.
- **`scripts/wsl2.sh` replaces `base.sh` and `cleanup.sh`.** It adds sudo (from
  the binhost), the `vagrant` user, the `en_US.UTF-8` locale and the files in
  `files/wsl2/`. As in the other boxes, `emerge` prefers binary packages, and
  there is no ebuild repository until you run `sudo emerge-webrsync`.
- **Windows drives** are mounted as the `vagrant` user, and not
  world-writable as WSL does by default (`/etc/wsl.conf`). Ansible ignores an
  `ansible.cfg` in a world-writable directory.

### WSL2 challenges

- **The first start never finished.** A stage3 has no machine-id, so systemd
  takes it for a first boot, and `systemd-firstboot` waits for answers at a
  console that nobody sees. The box masks it.
- **Name lookups hung.** Gentoo's `nsswitch.conf` asks `systemd-resolved`
  first, which hangs on the DNS proxy of WSL. The service and its sockets are
  masked, and lookups use the `resolv.conf` that WSL writes.
- **Programs complained about the locale.** `wsl.exe` sets `LANG` from the
  Windows display language, and a stage3 only has `C.UTF-8`. For a language
  other than US English, add it to `/etc/locale.gen` and run `locale-gen`.
- **Windows programs didn't start** ("Exec format error"), but only when no
  other distro was running. WSL registers its handler for them through
  `systemd-binfmt.service`, which systemd skips when no `binfmt.d` directory
  has a file, as on Gentoo. The handler is shared by all running distros, so
  Ubuntu running next to it hid the problem. The box has
  `/etc/binfmt.d/WSLInterop.conf`.
- **`getty@tty1` failed when other distros were running.** `/dev/tty1` is
  shared by all of them, and nobody can see that console anyway. It is masked.
- **Microsoft says to turn off the `systemd-tmpfiles` units too.** This box
  keeps them: many services need the directories in `/run` that they create.
  The reason given for turning units off is that they can break WSL, so
  `make test` checks that the X11 socket of WSLg, which lives in `/tmp`, is
  still there.

Tested on Windows 11 Home (WSL 2.7.11, Core Ultra 9 285K), amd64, built there
in Ubuntu's WSL distro: `make test PROVIDERS=wsl2` passes, with a boot of
about 1.5 s. The box is about 0.45 GB. Not tested yet: building on Linux, and
arm64.

## VirtualBox

`make build` also makes a VirtualBox box: always on a Mac, and on Linux when
VirtualBox is installed, as for the other boxes. It starts from the finished
libvirt image. `scripts/make-vbox-ovf.sh` wraps the disk in an OVF (UEFI
firmware, a virtio NIC, and a VirtIO SCSI disk on arm64 or SATA on amd64),
and Packer's `virtualbox-ovf` builder boots it and runs
`scripts/guest-additions.sh`, which does three things:

1. **Swaps the kernel for `sys-kernel/gentoo-kernel-bin`.** The image's
   kernel is `sys-kernel/gentoo-kernel`, built from source by Gentoo's
   release engineering, and its build tree is gone:
   `/lib/modules/<version>/build` points at a temporary directory that no
   longer exists, so no module can be compiled against it.
   `gentoo-kernel-bin` is the same distribution kernel, prebuilt, and it
   installs a prepared tree in `/usr/src/linux-<version>-gentoo-dist-bin`.
   The image's kernel is then removed, so the box carries one kernel.
2. **Builds the Guest Additions from Portage.** Neither kernel has
   VirtualBox's in-kernel drivers (`CONFIG_VBOXGUEST` is not set in either),
   so the modules come from `app-emulation/virtualbox-guest-modules`, built
   out of tree against that tree, and VBoxService, `mount.vboxsf` and
   `VBoxControl` from `app-emulation/virtualbox-guest-additions`. Both
   compile from VirtualBox's source, in a few minutes; their build tools
   come prebuilt from the binhost.
3. **Keeps updates working inside a VM.** The guest packages, and on arm64
   two of their build tools (`dev-build/kbuild` and `sys-devel/bin86`), are
   only in Gentoo's testing branch, so
   `/etc/portage/package.accept_keywords/hako-virtualbox` accepts them. The
   modules package has `USE=dist-kernel`
   (`/etc/portage/package.use/hako-virtualbox`), so Portage rebuilds the
   modules after every `gentoo-kernel-bin` update. The build also leaves a
   patch for `vboxguest` in
   `/etc/portage/patches/app-emulation/virtualbox-guest-modules/`, which
   Portage applies to those rebuilds too (see [Challenges](#challenges)).

Shared folders use vboxsf on arm64 and amd64 alike. (Alpine and NixOS fall
back to rsync on arm64, because their kernels have no VirtualBox modules
there; here the modules are built for either architecture.)

The cleanup zero-fills the free space instead of trimming it, as for every
VirtualBox box (VirtualBox ignores TRIM on VMDK disks).

### Challenges

- **No build tree for the image's kernel.** The Guest Additions' modules
  must be compiled against the running kernel, and the image ships none to
  compile against. Restoring the tree would mean rebuilding
  `gentoo-kernel` from source, which takes much longer than the box build.
  `gentoo-kernel-bin` exists for this case: the same kernel, prebuilt, with
  a tree for out-of-tree modules.
- **VBoxService never started on arm64.** Its unit has
  `ConditionVirtualization=oracle`. systemd detects VirtualBox from DMI
  (SMBIOS) data, and VirtualBox's Arm VMs have none, so
  `systemd-detect-virt` says `none` and the unit is skipped. A skipped unit
  is not a failed one, so `systemctl is-system-running` still said
  `running`. Shared folders worked anyway, since udev loads the modules. A
  drop-in, `/etc/systemd/system/virtualbox-guest-additions.service.d/hako.conf`,
  clears that condition and adds an `ExecCondition` that looks for
  VirtualBox's PCI vendor (`0x80ee`, the guest device `vboxguest` binds to)
  instead. `make test` checks that the service is active.
- **Some boots hung before SSH came up.** `vboxguest` 7.2.24 releases a
  kernel lock (RCU) that it never took, when it loads on Linux 6.5 or later
  ([VirtualBox issue 940](https://github.com/VirtualBox/virtualbox/issues/940)).
  Usually the kernel only logs a warning in `rcu_sched_clock_irq`, but about
  3% of boots with two CPUs froze: 9 of 300 with the original driver, none of
  290 with the fix. `files/virtualbox/vboxguest-rcu-unlock.patch` removes
  the extra unlock. When a VirtualBox release has the fix, the patch stops
  applying and the build fails: delete the patch then. In a VM made from an
  older box, delete it from `/etc/portage/patches` if a
  `virtualbox-guest-modules` update fails for that reason.

## Building

Host requirements that differ from the other boxes (`scripts/requirements.sh`):

- **Every host platform:** macOS (Apple Silicon or Intel) and Linux (arm64 or
  amd64). Ubuntu builds on macOS only, Arch Linux on amd64 only.
- **VirtualBox 7.1 or later** on a Mac, where the default `PROVIDERS`
  builds the VirtualBox box; optional on Linux, as for the other boxes.
- **`curl`**, which `scripts/cloud-image.sh` uses to find the latest image.
- **Linux, arm64:** AAVMF/edk2-aarch64 firmware instead of OVMF.
- **The fixtures** additionally use the `vagrant-qemu` plugin on Linux, if
  you want the two qemu fixtures there; `make test` on Linux uses only
  vagrant-libvirt.

Everything else is as for the other boxes: Packer, QEMU, `qemu-img`, `jq`, an
ISO tool (`xorriso` on Linux), Vagrant 2.4+ with vagrant-qemu (macOS) or
vagrant-libvirt (Linux), and access to `/dev/kvm` and libvirt on Linux.
`mise run deps` installs them and `mise run doctor` checks them (see
[Setting up with mise](../README.md#setting-up-with-mise)).

```bash
cd gentoo
make                    # build, then test (from the repo root: make gentoo-all)
make build              # only build, into boxes/
make test               # boot the box in boxes/ and check it
make publish            # GitHub release + ../gentoo.json
```

On Linux the build uses KVM and the distro's UEFI firmware (OVMF on amd64,
AAVMF/edk2-aarch64 on arm64; override with `EFI_CODE=... EFI_VARS=...`), and
`make test` uses vagrant-libvirt. On a Mac it uses HVF, Homebrew's firmware
and vagrant-qemu.

On Linux, libvirt needs the `libvirt` group in your session; if you just
joined it, log in again or run `newgrp libvirt` (or
`sg libvirt -c 'make'`).

## Testing

- `make test` checks the box itself, as for every hako box (see
  [Testing](../README.md#testing)): boot time, SSH, one network file, a
  second boot, Docker. It boots with each provider's default mode, so BIOS
  on amd64.
- `make test` on the VirtualBox box also checks that VBoxService is active,
  that `vboxguest` has the RCU fix and that `/vagrant` is a vboxsf mount.
- `make fixtures-test` boots the example Vagrantfiles above, in each boot
  mode, and checks that the guest booted in the mode its name claims (see
  [Testing example Vagrantfiles](../README.md#testing-example-vagrantfiles)).
  Gentoo was the first box with fixtures. The VirtualBox fixtures
  (`virtualbox-uefi`, and `virtualbox-bios` on amd64) also check the
  default `/vagrant` shared folder.
