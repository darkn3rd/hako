# hako

Small, fast-booting Vagrant boxes for Macs (Apple Silicon and Intel), built
with Packer from the distribution's official **cloud image** and published on
this repository's GitHub Releases with a Vagrant box catalog.

| Box                 | Architecture | Providers                                     |
|---------------------|--------------|-----------------------------------------------|
| `hako/ubuntu-26.04` | arm64        | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |
| `hako/ubuntu-26.04` | amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox`, `hyperv` (new, not yet published) |
| `hako/archlinux`    | amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` (new, not yet published) |
| `hako/gentoo`       | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox`, `hyperv` (amd64), `wsl2` (amd64) |
| `hako/rockylinux-10` | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox`, `hyperv` (amd64; new, not yet published) |
| `hako/almalinux-10` | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox`, `hyperv` (amd64; new, not yet published) |
| `hako/debian-13`    | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox`, `hyperv` (amd64; new, not yet published) |
| `hako/ubuntu-26.04-docker` | arm64, amd64 (Intel x86) | `vz` (vagrant-vz): `hako/ubuntu-26.04` with Docker, see [Ubuntu with Docker](#ubuntu-with-docker-vz) |
| `hako/fedora-45`    | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |
| `hako/alpine-3.24`  | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |
| `hako/freebsd-15.1` | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |
| `hako/nixos-26.05`  | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |
| `hako/endeavouros`  | arm64, amd64 (Intel x86) | `libvirt` (vagrant-qemu, vagrant-libvirt), `virtualbox` |

`hyperv` is Vagrant's built-in Hyper-V provider on Windows; see
[Hyper-V](#hyper-v). `wsl2` is for WSL2 on Windows, Home included; see
[WSL2](#wsl2).

Both architectures share one box name; Vagrant picks the one matching the
host. Each is built natively on a host of its own architecture (never
emulated), so arm64 boxes come from an Apple Silicon Mac and amd64 boxes from
an Intel one.

Catalogs: [`ubuntu-26.04.json`](ubuntu-26.04.json), [`almalinux-10.json`](almalinux-10.json),
[`rockylinux-10.json`](rockylinux-10.json), [`debian-13.json`](debian-13.json), [`freebsd-15.1.json`](freebsd-15.1.json), [`nixos-26.05.json`](nixos-26.05.json), [`endeavouros.json`](endeavouros.json), [`fedora-45.json`](fedora-45.json),
[`alpine-3.24.json`](alpine-3.24.json), [`gentoo.json`](gentoo.json) and `archlinux.json` (created by the corresponding distro's first `make publish` if absent)

Each distribution builds from its own directory, [`ubuntu/`](ubuntu),
[`archlinux/`](archlinux), [`gentoo/`](gentoo), [`rockylinux/`](rockylinux),
[`almalinux/`](almalinux), [`debian/`](debian), [`fedora/`](fedora), [`alpine/`](alpine), [`freebsd/`](freebsd), [`nixos/`](nixos) and [`endeavouros/`](endeavouros).
The rest of this README describes the Ubuntu box;
see [Arch Linux](#arch-linux), [Rocky Linux](#rocky-linux),
[AlmaLinux](#almalinux), [Debian](#debian), [Fedora](#fedora), [Alpine Linux](#alpine-linux), [FreeBSD](#freebsd), [NixOS](#nixos) and [EndeavourOS](#endeavouros) for how those differ, and
[gentoo/README.md](gentoo/README.md) for the Gentoo box.

## Why

The `bento/ubuntu-26.04` box (202606.01.0) waits two minutes on every boot:
the installer's netplan file renames the NIC by MAC address while bento's own
netplan file configures `eth0`, so `systemd-networkd-wait-online` times out
([chef/bento#1709](https://github.com/chef/bento/issues/1709)).

hako boxes start from Ubuntu's cloud image instead of an installer ISO and
ship with exactly one netplan file that matches any ethernet NIC by name
(`e*`): no MAC address, no `set-name`. Measured with `systemd-analyze`:

| Host                       | Provider      | Boot  | `vagrant up` |
|----------------------------|---------------|-------|--------------|
| Apple Silicon (arm64)      | both          | ~5 s  | 20-30 s      |
| Intel Mac (amd64)          | vagrant-qemu  | ~11 s | ~28 s        |
| Intel Mac (amd64)          | VirtualBox    | ~14 s | ~50 s        |

## Using the box

The catalog is not on HashiCorp's registry, so point `box_url` at it. It's
served by GitHub Pages, from this repository's `main` branch:

```ruby
Vagrant.configure("2") do |config|
  config.vm.box     = "hako/ubuntu-26.04"
  config.vm.box_url = "https://darkn3rd.github.io/hako/ubuntu-26.04.json"
  # config.vm.box_version = "2026.11.10"   # optional pin

  # vagrant-qemu (libvirt box format)
  config.vm.provider "qemu" do |qe|
    qe.memory = "2G"
    qe.smp    = 2
  end

  # VirtualBox 7.1+ (Apple Silicon or Intel)
  config.vm.provider "virtualbox" do |vb|
    vb.memory = 2048
    vb.cpus   = 2
  end
end
```

```bash
vagrant up --provider=qemu
```

```bash
vagrant up --provider=virtualbox
```

Because the catalog has a `versions` list, `vagrant box outdated` and
`vagrant box update` work as with any registry box.

### Architecture

Use Vagrant 2.4 or newer. It reads the `architecture` of each catalog entry
and, by default (`config.vm.box_architecture = :auto`), downloads the box for
the host: arm64 on Apple Silicon, amd64 on Intel. Nothing needs to be set.
Older Vagrant ignores the architecture and can download the wrong one.

To choose an architecture yourself, for example for a remote host:

```ruby
config.vm.box_architecture = "amd64"
```

When a version has both architectures, the catalog marks amd64 as
`default_architecture`. Vagrant only falls back to it when the host's
architecture isn't in the catalog.

A catalog on disk works the same way, which is how `make test` runs boxes
before they are published:

```ruby
config.vm.box_url = "file:///path/to/hako/boxes/ubuntu-26.04.local.json"
```

### VirtualBox on Windows with Hyper-V

If Windows runs Hyper-V, use the `hyperv` box where there is one
([Hyper-V](#hyper-v): Ubuntu, Debian, Rocky Linux, AlmaLinux and Gentoo;
until it is published, build it). VirtualBox works there too, but it has to
run on top of Hyper-V, and some boots stall before SSH comes up.

On Windows Server 2025 (VirtualBox 7.2.24, a 4-CPU Intel NUC), 8 of 100 boots
of the Debian box had no SSH after two minutes; the others usually took about
30 seconds.

| CPUs and firmware | No SSH after two minutes |
|-------------------|--------------------------|
| 1, UEFI           | 1 of 20                  |
| 2, UEFI           | 2 of 20                  |
| 3, UEFI           | 4 of 20                  |
| 4, UEFI           | 0 of 20                  |
| 2, BIOS           | 1 of 20                  |

These numbers are too small to say that one setting is better than another.
Setting `--paravirt-provider hyperv` didn't stop the stalls either (3 of 12).
Most were early in the kernel's startup, and none showed the Guest Additions
driver loaded, so this isn't a Guest Additions problem.

- **If a boot stalls,** stop the VM and start it again:
  `vagrant halt --force`, then `vagrant up`.
- **The first boot of a new VM is slower.** It spent about 40 seconds in the
  firmware before Linux started. Vagrant's default `boot_timeout` (300
  seconds) is long enough; don't set it much lower.
- **`VERR_NEM_NOT_AVAILABLE`** means the Windows Hypervisor Platform is off.
  VirtualBox needs it when Hyper-V is on. From an elevated PowerShell, then
  restart Windows:

  ```powershell
  Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform
  ```

### What is in the box

- Ubuntu 26.04 server cloud image (arm64 or amd64), packages upgraded at build time.
- User `vagrant` (password `vagrant`), passwordless sudo, Vagrant's insecure
  public keys (RSA and ed25519); Vagrant swaps in a per-VM key on first `up`.
- One netplan file, `/etc/netplan/01-hako-netcfg.yaml`: DHCP on every NIC
  named `e*`. Its id sorts last, so per-interface configs added later (a
  Vagrant `private_network`, a cloud-init seed) win for their NIC.
- cloud-init stays installed but only reacts to a NoCloud/ConfigDrive seed.
  With no seed (a plain `vagrant up`) it is disabled for that boot and costs
  nothing; `config.vm.cloud_init` and vagrant-qemu's private networks still
  work.
- Empty `/etc/machine-id` and no SSH host keys: each VM gets its own on
  first boot (`hako-ssh-hostkeys.service` runs `ssh-keygen -A` before
  `ssh.socket` starts).
- Only the running kernel; no kernel headers (except in the VirtualBox box).
- `apt-daily*` timers and `unattended-upgrades` disabled, so nothing holds
  the dpkg lock while you provision.
- 64 GB sparse disk, already grown. Box files are about 0.7 GB (libvirt)
  and 0.8 GB (virtualbox).
- VirtualBox box only: Guest Additions (shared folders via `vboxsf`), with
  build tools and kernel headers kept so the modules rebuild on kernel
  upgrades.
- Ready for Docker: the kernel and its installed modules have everything
  Docker needs (checked by every `make test`, see Testing). Docker itself is
  not preinstalled; `sudo apt-get install docker.io` (or Docker's own
  packages) works as-is.

## Building

Requirements (macOS, Apple Silicon or Intel): Packer 1.9+ (`brew install
hashicorp/tap/packer`), QEMU (Homebrew), VirtualBox 7.1+ for the VirtualBox
box, Vagrant 2.4+ with the `vagrant-qemu` plugin, `jq`, and `gh` for publishing.
`mise run deps` installs them (see below).

### Building on Windows

Two boxes can be built on Windows itself: the [WSL2 one](#wsl2), which is the
default there for `gentoo/`, and Gentoo's [Hyper-V one](#building-it-on-windows)
(`PROVIDERS=hyperv`, which needs Hyper-V, so not Windows Home, and a few more
tools). In an MSYS2 or Cygwin shell, `mise run deps`
installs what is missing and `mise run doctor` checks the machine, including the
Windows features that WSL2 needs (see [below](#setting-up-with-mise)). `make`
needs a Unix shell, with the tools on its `PATH`:

- **MSYS2** is the shell to use. It ignores most of the Windows `PATH`, so
  install the tools in it: `pacman -S make jq perl openssh` (`shasum` comes with Perl),
  and `git` for `scripts/test-results`.
  `make publish` also needs `gh`. To use the one installed in Windows, set
  `MSYS2_PATH_TYPE=inherit` in Windows before opening the shell.
- **PowerShell** has no Unix shell on its `PATH`, and `make` stops with a
  message that says so. Go through MSYS2 instead, in the distro's directory
  (MSYS2 is in `C:\tools\msys64` when Chocolatey installed it):

  ```powershell
  & "C:\msys64\msys2_shell.cmd" -defterm -no-start -here -msys -c "make build test PROVIDERS=wsl2"
  ```

  Add `-use-full-path` before `-c` to keep the Windows `PATH`, for `gh`.
- **Cygwin** works too: `apt-cyg install make jq curl perl openssh`, or with
  Chocolatey, in an elevated PowerShell:

  ```powershell
  choco install -y --source=cygwin make jq curl perl openssh
  ```

  A package name it doesn't know is skipped without an error, so check with
  `mise run doctor`. To run `make` from PowerShell, in the distro's directory:

  ```powershell
  $env:CHERE_INVOKING = 1
  & "C:\tools\cygwin\bin\bash.exe" --login -c "make build test"
  ```

Git Bash isn't needed. If you already have it, it works as well, with `make` and
`jq` installed in Windows.

[`scripts/windows/`](scripts/windows/README.md) has a script that sets up a new
Windows machine for all of this: Hyper-V, WSL2, VirtualBox, the tools, MSYS2
and Cygwin.

### Setting up with mise

Each distro directory has its own `mise.toml` (there is none at the repo
root). It pins the command-line tools (`packer`, `jq`, `gh`) and has tasks
for setting up and checking the machine. Building, testing and publishing
stay in the Makefile; the matching mise tasks just call it:

```bash
cd ubuntu
mise trust
mise run deps                   # packer/jq/gh, then QEMU, Vagrant, plugins, ... for this platform
mise run doctor                 # check everything, with the commands that fix what's missing
mise run build                  # = make build; extra arguments pass on: mise run build PROVIDERS=libvirt
```

| Task | What it runs |
|---|---|
| `mise run deps` | `mise install packer jq gh`, then `scripts/install-deps` (`--dry-run` prints the commands instead; `--virtualbox` adds VirtualBox on Linux) |
| `mise run doctor` | `scripts/doctor` |
| `mise run build`, `test`, `all`, `publish`, `clean` | the `make` target of the same name |

`scripts/install-deps` installs only what's missing, with the platform's
package manager:

- **macOS:** Homebrew installs QEMU (with its UEFI firmware), Vagrant, and
  VirtualBox where the distro builds that box.
- **Debian/Ubuntu, Arch, Fedora:** the package manager (with sudo) installs
  QEMU for the host's architecture, OVMF/AAVMF firmware, `xorriso`, libvirt
  and the headers `vagrant-libvirt` builds against. It then enables
  `libvirtd` and adds you to the `kvm` and `libvirt` groups (log in again
  afterwards).
- **Vagrant on Linux:** on Debian/Ubuntu and Fedora it comes from
  HashiCorp's repository, since distro packages are older than 2.4. On Arch
  it comes from the AUR through `paru` or `yay`, if one is installed.
- **Windows, for the Hyper-V box** (`PROVIDERS=hyperv mise run deps`, Gentoo):
  the same, plus `xorriso` and `qemu-img` in MSYS2. It only says how to install
  Packer and Vagrant for Windows.
- **Windows, for the WSL2 box:** `pacman` in MSYS2, or `apt-cyg` in Cygwin,
  installs `make`, `jq`, `curl`, Perl and OpenSSH. It only says how to turn on
  Windows features or add a WSL distro, and does nothing more.
- **Then, on macOS and Linux:** the Vagrant plugin `make test` uses (`vagrant-qemu`
  on macOS, `vagrant-libvirt` on Linux), and Vagrant's insecure key, which
  the build logs in with.

VirtualBox is optional on Linux, so it's installed only when asked for:
`mise run deps --virtualbox` (or `PROVIDERS="libvirt virtualbox"`). On
Debian/Ubuntu (amd64), it comes from Oracle's apt repository, with the
running kernel's headers for its `vboxdrv` driver; distro packages lag
behind. Elsewhere, the script points to the download page. Rocky Linux and
AlmaLinux need VirtualBox 7.2.18 or later, whose Guest Additions build for
the EL 10.3 kernel.

With VirtualBox installed, the script also sets
`options kvm enable_virt_at_load=0` in `/etc/modprobe.d/kvm-virtualbox.conf`
and reloads KVM if no KVM VM is running. KVM and VirtualBox both need the
CPU's VT-x/AMD-V, and only one can hold it at a time. Since Linux 6.12, KVM
takes it as soon as its module loads, so VirtualBox VMs fail to start with
`VERR_VMX_IN_VMX_ROOT_MODE` even when no KVM VM runs. With the setting off,
KVM holds VT-x only while a KVM VM runs, and the two take turns, as
`make build` does: QEMU builds the image, then VirtualBox adds the Guest
Additions. They still can't run VMs at the same time.

`scripts/doctor` is read-only. It checks:

- that the distro builds on this host (Ubuntu: macOS only; Arch Linux: amd64
  only; Gentoo, Rocky Linux, AlmaLinux, Debian, Fedora, Alpine Linux, FreeBSD, NixOS and EndeavourOS: macOS or Linux,
  arm64 or amd64), and that the shell isn't running under Rosetta on Apple Silicon;
- hardware virtualization (HVF on macOS, a usable `/dev/kvm` on Linux);
- mise (optional), Packer 1.9+ and the plugins the templates need, QEMU for
  the host's architecture, `qemu-img`, the UEFI firmware, an ISO tool for
  the build's cloud-init seed and `jq`;
- Vagrant 2.4+, its insecure key, and the plugin `make test` uses:
  `vagrant-qemu` on macOS, or `vagrant-libvirt` plus access to libvirt and
  its `default` storage pool on Linux;
- VirtualBox 7.1+ where the distro builds a VirtualBox box (7.2.18+ for
  Rocky Linux and AlmaLinux), and on Linux, that KVM doesn't hold VT-x while
  idle (`PROVIDERS=libvirt mise run doctor` skips these);
- `gh` signed in (a warning only: just `make publish` needs it), and free
  disk space.

When something fails, the fixes start with `mise run deps`, followed by the
individual commands for this platform (Homebrew, apt, pacman, dnf or apt-cyg).
Exit status is 1 if any check fails; warnings don't
fail it.

On Windows, `doctor` checks for the WSL2 box where the distro has one: the
tools, the WSL distro to build in, and that Virtual Machine Platform is on.
`PROVIDERS=hyperv mise run doctor` checks what testing a Hyper-V box needs, and
for Gentoo also what building it needs: the tools, that Hyper-V and its
PowerShell module are on, that you may manage it, and which switch and address
the build would use. Windows Home doesn't have Hyper-V, so there it says so and
stops: the box can't be tested there, but it can be built in WSL2. So can the
other boxes: WSL2 with nested virtualization counts as a Linux host. (Not
Ubuntu's, which are built on macOS only so far.)

Both scripts work without mise too (`scripts/doctor`,
`scripts/install-deps`). What a distro needs is in its
`scripts/requirements.sh`; the shared code is in `scripts/doctor-lib.sh` and
`scripts/install-deps-lib.sh` at the repo root.

Commands and paths in Building, Testing and Publishing are relative to
`ubuntu/`. From the repo root, prefix the target with the distro instead:
`make ubuntu-build`, `make ubuntu-test`, `make ubuntu-publish`.

```bash
cd ubuntu
make build                      # both providers, VERSION = today (YYYY.MM.DD)
```

```bash
make build PROVIDERS=libvirt    # only the libvirt box
```

The same commands build on both kinds of Mac; the Makefile picks the
architecture from `uname -m`:

| Mac | `ARCH` | Builds |
| --- | --- | --- |
| Apple Silicon | `arm64` | arm64 boxes, with `qemu-system-aarch64` and an Arm VirtualBox VM |
| Intel | `amd64` | amd64 boxes, with `qemu-system-x86_64` and an x86 VirtualBox VM |

Each Mac builds only its own architecture, natively under Apple's Hypervisor
framework; the build never emulates the other one. So `ARCH` has to match the
Mac, and setting `ARCH=amd64` on Apple Silicon fails rather than cross-building.

On Apple Silicon, run `make` from a native (arm64) shell. A terminal running
under Rosetta reports `x86_64`, so the Makefile stops with an error there
instead of starting an amd64 build. `arch -arm64 make build` runs it natively.

The Makefile looks up QEMU's firmware directory once with `brew --prefix`
(`/opt/homebrew` on Apple Silicon, `/usr/local` on Intel). Override it with
`QEMU_SHARE=...` if QEMU is installed elsewhere. The cloud image, QEMU binary,
machine type, EFI firmware and VirtualBox platform are all chosen from `ARCH`
(see `locals` in `packer/variables.pkr.hcl` and `scripts/make-vbox-ovf.sh`).

Boxes land in `boxes/`, named
`ubuntu-26.04-<version>-<provider>-<arch>.box`.

### Source images

Every build starts from an image downloaded from the distribution (160 MB to
1.2 GB). `scripts/fetch-source.sh` keeps these downloads in one directory per
user, so builds of any distro, branch or worktree download each image once:

| Setting | Directory |
|---|---|
| `HAKO_SOURCE_DIR` not set | `~/.cache/hako/sources` (`$XDG_CACHE_HOME/hako/sources` if that is set) |
| `HAKO_SOURCE_DIR=/path` | `/path`, which must exist |

Each build still asks the distribution for the current checksum. An image
with that checksum is used from the directory; otherwise it is downloaded
under a temporary name, checked, and only then renamed. The whole file is
checked every time, so a damaged file is replaced, and an image rebuilt under
the same URL is downloaded again. File names start with the checksum, for
example `3deac6366b7ab3a2-ubuntu-26.04-server-cloudimg-amd64.img`.

To share the downloads between machines, create a directory on a file share
and set the variable on each of them, with an absolute path:

```bash
mkdir /Volumes/nas/hako-sources                      # once
export HAKO_SOURCE_DIR=/Volumes/nas/hako-sources     # e.g. in ~/.zshrc
make ubuntu-build
```

- **Several builds at once** are safe, on one machine or several. No locks
  are used, so builds that need the same missing image at the same moment
  each download it, and one copy is kept.
- **If the directory is missing** (a share that is not mounted), the build
  says so and uses the default directory. It never creates the directory you
  set, since that could fill the local disk under a mount point.
- **If the share is read-only or full**, images already on it are used, and
  new ones go to the default directory.
- **If the share hangs**, so does the build, as with any other program
  reading from it. Unset `HAKO_SOURCE_DIR` to build without it.

Old images are not removed. The directory holds nothing else, so to clear it,
delete its files while no build is running:

```bash
ls -lh ~/.cache/hako/sources
rm -rf ~/.cache/hako/sources          # or the files in HAKO_SOURCE_DIR
```

Earlier versions left downloads in `<distro>/packer/packer_cache/` and
`~/.cache/hako/freebsd/`. Both can be deleted too.

`CLOUD_IMAGE_URL=... CLOUD_IMAGE_CHECKSUM=sha256:...` builds from another
image (`HELPER_IMAGE_URL` and `HELPER_IMAGE_CHECKSUM` for NixOS and
EndeavourOS), and it is kept the same way. Packer handles these itself, as
before: a local file, and a checksum that is not a sha256 or sha512 value
(such as `none` or `file:https://...`).

What each distro keeps there:

- **Ubuntu, Arch Linux, Gentoo, Rocky Linux, AlmaLinux, Debian, Fedora and
  Alpine Linux:** the cloud image.
- **FreeBSD:** the `.xz` download, unpacked into `output-source/` for each
  build and deleted after it.
- **NixOS and EndeavourOS:** the Debian image for the helper VM, the same
  file that the Debian box uses. The rest is downloaded inside that VM and
  not kept: the NixOS channel, and for EndeavourOS the Arch root file system
  (the arm64 one has a signature but no published SHA-256).

`scripts/test-fetch-source.sh` tests the script without a network.

### libvirt

Packer's `qemu` builder boots the cloud image itself as the disk
(`disk_image = true`) with HVF acceleration and UEFI (`virt` machine on
arm64, `q35` on amd64). A NoCloud seed
(`cloud-init/`), attached as a `cidata` CD only during the build, creates
the `vagrant` user. `scripts/base.sh` upgrades packages and installs the
files in `files/`. The VM then reboots into the upgraded kernel and
`scripts/kernel.sh` purges the old kernel and the headers. `scripts/cleanup.sh`
runs `cloud-init clean`, empties the machine-id, removes host keys, logs and
caches, and trims free space so `qemu-img` can compress the image. The
`vagrant` post-processor packages the qcow2 and `metadata.json` as a libvirt
box. Packer prepends a `libvirt.driver = "qemu"` block to the box's
Vagrantfile; vagrant-qemu ignores it.

### virtualbox

Packer cannot turn a qcow2 into a VirtualBox VM, and two ways were
considered:

1. **Reuse the libvirt image** (chosen). `scripts/make-vbox-ovf.sh`
   converts the finished qcow2 to VMDK and wraps it in a VirtualBox OVF
   for the same architecture (EFI and a VirtIO NIC; VirtIO storage on arm64,
   SATA on amd64). Packer's `virtualbox-ovf` builder
   imports it, installs the Guest Additions and runs the same cleanup, which
   zero-fills free space here (VirtualBox ignores TRIM on VMDK disks).
2. An autoinstall ISO build (bento-style). It would need its own installer
   config and care to avoid the stale installer netplan file that causes
   the bento delay, and the result would differ from the cloud-image base
   used everywhere else.

Option 1 keeps a single base: both boxes are the same configured cloud
image, the VirtualBox build is short, and no installer runs at all.

**`vboxguest` can hang a boot.** VirtualBox's own guest driver releases a
kernel lock (RCU) that it never took, when it loads on Linux 6.5 or later
([VirtualBox issue 940](https://github.com/VirtualBox/virtualbox/issues/940),
still open in 7.2.24). Usually the kernel only logs a warning in
`rcu_sched_clock_irq`, but some boots freeze before SSH comes up: 9 of 300
in a test with Gentoo and two CPUs, and none of 290 with the fix. Each box
avoids it in one of two ways, and `make test` checks for it:

- Ubuntu, Debian, Fedora, Rocky Linux and AlmaLinux build the driver from the
  Guest Additions ISO. `scripts/vbox-guest-additions.sh` fixes the source
  before it installs it, so modules rebuilt for a later kernel have the fix
  too. Installing other Guest Additions in a VM (the vagrant-vbguest plugin
  does this) brings the bug back until VirtualBox fixes it.
- NixOS uses the driver in the Linux kernel, which does not have the bug.
  Alpine, Arch Linux and EndeavourOS always did.

### Hyper-V

```bash
make build PROVIDERS=hyperv      # amd64 hosts only; also builds the libvirt image if there is none
```

Ubuntu, Debian, Rocky Linux, AlmaLinux and Gentoo have a Hyper-V box (amd64
only). It isn't in the default `PROVIDERS`: name it. Gentoo's can also be
[built on Windows](#building-it-on-windows). On macOS and Linux no Windows
machine is needed, because Packer's Hyper-V builders aren't used: like the
VirtualBox box, it is made from the finished libvirt image, which stays as it
is. It must be the image in the libvirt box of the same `VERSION` (today,
unless you pass one), or the build stops: an image is never packaged under
another date.

1. Packer boots a copy of the image under QEMU (`packer/hyperv.pkr.hcl`), and
   `scripts/hyperv.sh` installs the guest daemons and `cifs-utils`:

   | Distro | Guest daemons |
   |---|---|
   | Ubuntu | `linux-cloud-tools-virtual`, plus the package for the box's kernel |
   | Debian | `hyperv-daemons` |
   | Rocky Linux, AlmaLinux | `hypervkvpd`, `hypervvssd` |
   | Gentoo | none packaged: built from `tools/hv` in `sys-kernel/gentoo-sources` |

   The KVP daemon tells Hyper-V the VM's IP address, which is how Vagrant
   finds the VM. `cifs-utils` is for Vagrant's shared folders, which are SMB
   mounts on Hyper-V.
2. `../scripts/hyperv-guest.sh` puts `hv_vmbus`, `hv_storvsc` and `hv_netvsc`
   in the initramfs and stops the build if they aren't there: the build VM's
   disk is virtio, so a box that can't find a Hyper-V disk would otherwise
   only show up on Windows.
3. `../scripts/make-hyperv-box.sh` converts the image to a dynamic VHDX and
   adds the VM configuration, a small XML file that Vagrant turns into a new
   VM.

What was particular to each distro, and the problems met, are in its README:
[Ubuntu](ubuntu/README.md#hyper-v), [Debian](debian/README.md#hyper-v),
[Rocky Linux](rockylinux/README.md#hyper-v),
[AlmaLinux](almalinux/README.md#hyper-v) and
[Gentoo](gentoo/README.md#hyper-v).

The VM is **Generation 2** (UEFI), with 2 CPUs and 2 GB of memory (not
dynamic), and Secure Boot is off, because Gentoo's boot loader and kernel
aren't signed. For the other four you can try it with Microsoft's certificate
for Linux, with the VM stopped (not tested):
`Set-VMFirmware <vm> -EnableSecureBoot On -SecureBootTemplate MicrosoftUEFICertificateAuthority`.

#### Building it on Windows

Gentoo's Hyper-V box can be built and tested on one Windows machine with
Hyper-V, in an elevated shell (or as a member of Hyper-V Administrators):

```bash
make build test PROVIDERS=hyperv HYPERV_SWITCH="Default Switch"
```

There is no libvirt image to start from, so Packer boots the cloud image on
Hyper-V (`packer/hyperv-iso/`) and runs the scripts of both builds in it. The
result is the same kind of box, in `boxes/`.

- **Tools.** Packer and Vagrant for Windows (`choco install packer vagrant`),
  and in MSYS2:
  `pacman -S make jq perl xorriso mingw-w64-ucrt-x86_64-qemu-image-util`. Use
  its **UCRT64** shell, where `qemu-img` is on the `PATH`, with
  `MSYS2_PATH_TYPE=inherit` set in Windows so that it finds Packer and Vagrant.
  From PowerShell:

  ```powershell
  & "C:\msys64\msys2_shell.cmd" -defterm -no-start -here -ucrt64 -use-full-path -c "make build test PROVIDERS=hyperv"
  ```

  Cygwin works too, but has no `qemu-img` or `xorriso` of its own. Install
  those two in MSYS2 and add its directories to the **end** of Cygwin's `PATH`
  (`C:\tools\msys64` when Chocolatey installed it):

  ```bash
  PATH="$PATH:/cygdrive/c/msys64/ucrt64/bin:/cygdrive/c/msys64/usr/bin"
  ```
- **The build VM's address.** Packer normally asks Hyper-V for it, which gets it
  from the KVP daemon in the VM, and the cloud image has none yet. So the VM gets
  a fixed address through its cloud-init seed. `../scripts/hyperv-network.ps1`
  picks a free one on the switch's network, with Windows as the gateway, on
  every build, since the network of "Default Switch" can change.
- **`HYPERV_SWITCH`** names the switch. Without it the build takes the only
  switch there is, or "Default Switch". An internal switch you made yourself
  needs NAT (`New-NetNat`), because the build downloads packages.
- **`HYPERV_ADDRESS`** sets the address. On an external switch it is required:
  the VM is then on your own network, so use an address that is free there.
- `make test` doesn't use that address. It needs DHCP on the switch, like any
  VM made from the box.
- Tested on Windows Server 2025 with an internal switch and NAT. "Default
  Switch" (Windows 10 and 11) and external switches haven't been tried. WSL's
  own switch doesn't work: Windows couldn't reach a VM on it.

#### Using it

On Windows, from an elevated PowerShell (or as a member of Hyper-V
Administrators):

```ruby
Vagrant.configure("2") do |config|
  config.vm.box     = "hako/debian-13"
  config.vm.box_url = "https://darkn3rd.github.io/hako/debian-13.json"
  config.vm.network "public_network", bridge: "Default Switch"
  config.vm.synced_folder ".", "/vagrant", disabled: true
  config.vm.provider "hyperv" do |hv|
    hv.memory = 2048
    hv.cpus   = 2
  end
end
```

```powershell
vagrant up --provider=hyperv
```

- **Network switch.** The VM needs a virtual switch with DHCP. Windows 10 and
  11 have one, "Default Switch". Windows Server has none until you create it:
  use an external switch (`New-VMSwitch`) on a network with DHCP. With one
  switch Vagrant uses it; with several it asks, unless `bridge:` names one.
- **Shared folders** are SMB mounts, and Vagrant asks for your Windows user
  name and password. The box has `cifs-utils` for them. The example turns the
  default one off; remove that line to use it. The
  [`hyperv-smb` fixture](#the-smb-shared-folder-fixture) tests it, and lists
  what sharing a folder changes in Windows.
- **Network boot is tried first.** Vagrant creates the VM before it attaches
  the disk, so Hyper-V puts the network adapter ahead of the disk, and each
  start waits for network boot to give up. A box can't change that. To fix it
  for a VM, once, with the VM stopped:

  ```powershell
  Set-VMFirmware <vm> -FirstBootDevice (Get-VMHardDiskDrive <vm>)
  ```
- **SSH can time out right after `vagrant reload`,** though the VM is up.
  Vagrant tries the VM's last address while it still boots; when looking that
  address up fails, Windows sends its traffic through the default route for a
  while. Run the command again. `make test` and the fixtures wait for SSH.

### WSL2

```bash
make build PROVIDERS=wsl2        # on Windows with WSL2, or on Linux
```

Only distributions that Microsoft's own list (`wsl --list --online`) doesn't
have get a WSL2 box. So far that is Gentoo; what is particular to it is in
[gentoo/README.md](gentoo/README.md#wsl2).

WSL2 runs on the same hypervisor as Hyper-V, but its images are not Hyper-V
images. WSL starts one VM of its own with Microsoft's kernel, and every
distro runs in it. A distro is only a root filesystem: no kernel, boot
loader, disk or network configuration. So this box isn't made from the
libvirt image, and building it needs no Packer, QEMU or hardware
virtualization:

1. The Makefile downloads the distribution's root filesystem tarball and
   checks its sha256.
2. `../scripts/wsl2-rootfs.sh` unpacks it in a temporary directory, runs the
   distro's `scripts/wsl2.sh` in a chroot as root, and packs the result as a
   `.wsl` file, which is a gzipped tar. On Linux it uses `sudo`. On Windows
   (MSYS2 or Cygwin) it runs in the default WSL distro, or the one named in
   `WSL_BUILD_DISTRO`, and installs nothing there.
3. `../scripts/make-wsl2-box.sh` packs that as a Vagrant box.

`PROVIDERS=wsl2 mise run doctor` checks a machine for this; on Windows,
`mise run doctor` is enough.

**Box format.** An uncompressed tar with three files:

| File | Contents |
|---|---|
| `metadata.json` | `{"provider": "wsl2", "architecture": "amd64"}` |
| `box.wsl` | the image, for `wsl --import` or `wsl --install --from-file` |
| `Vagrantfile` | the Vagrantfile that every hako box has |

What a provider can count on in the image:

- The default user is `vagrant` (uid 1000), with passwordless sudo and the
  insecure public keys of Vagrant. It has no password.
- systemd is on, and `systemctl is-system-running --wait` returns once the
  distro has started. It says `running`, or `degraded` when another distro
  with systemd is already running: all WSL2 distros share one cgroup tree, and
  `user@<uid>.service` then fails with "Device or resource busy". Every distro
  has this, Microsoft's Ubuntu included; only systemd user sessions are
  missing.
- sshd is installed but **not started**. All WSL2 distros share one network,
  so only one can listen on port 22. To use SSH, write a `Port` to a file in
  `/etc/ssh/sshd_config.d/` and start `sshd.service`; Windows reaches it on
  `127.0.0.1`. Host keys are made on the first start of each distro.

**Using it.** Vagrant needs the
[vagrant-wsl2](https://github.com/darkn3rd/vagrant-wsl2) plugin:

```powershell
vagrant plugin install vagrant-wsl2
```

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/gentoo"
  config.vm.box_url = "https://darkn3rd.github.io/hako/gentoo.json"
  config.vm.provider :wsl2
end
```

The image also works without Vagrant (WSL 2.4.4 or later), from
`output-wsl2/` after a build:

```powershell
wsl --install --from-file hako-gentoo-amd64.wsl
```

That adds a distro named `hako-gentoo`. `wsl --unregister hako-gentoo`
deletes it and everything in it.

## Testing

```bash
make test
```

For each provider this writes a local catalog (`boxes/ubuntu-26.04.local.json`
with `file://` URLs), removes any cached copy of that box version, runs
`vagrant up` in a scratch directory (`--provider=qemu` for the libvirt box),
and then:

- fails if `systemd-analyze time` reports a boot over `MAX_BOOT` seconds
  (default 15);
- checks SSH, passwordless sudo, exactly one netplan file and
  `systemctl is-system-running` = `running`;
- VirtualBox only: mounts the project as a `vboxsf` shared folder;
- reboots with `vagrant reload` and checks SSH again;
- runs Moby's [`check-config.sh`](third_party/moby/check-config.sh) in the
  VM and fails if a feature Docker requires is missing (optional ones such as
  ZFS are only reported);
- loads the kernel modules Docker uses (`overlay`, `br_netfilter`, `veth`,
  netfilter/NAT), since `check-config.sh` only reads the kernel config and
  would not notice a module file missing from the box;
- unless `DOCKER_TEST=0`: installs Docker in the test VM (not the box), runs
  a container with outbound HTTP and serves a page on a published port;
- destroys the VM.

`make test DOCKER_TEST=0` skips the Docker install, for example without
Docker Hub access; the kernel and module checks still run.

The cached box is removed with `vagrant box remove --provider ...` but
without `--architecture`: Vagrant 2.4.9 then wrongly reports that the
architecture is not installed (seen on arm64 and amd64), which would leave an
old build in the cache. All Vagrant commands run from a scratch directory,
because Vagrant loads the first Vagrantfile it finds walking up from the
current directory, and an unrelated one in a parent of the repository would
break the run.

The WSL2 box can only be tested on Windows too, in an MSYS2 or Git Bash shell,
which doesn't have to be elevated: `make test PROVIDERS=wsl2`. It doesn't use
Vagrant: `scripts/test-wsl2.sh` calls `wsl.exe` itself. It imports
the box as a distro named `hako-test-gentoo-<number>`, checks it and removes
it, and leaves other distros alone.

The Hyper-V box can only be tested on Windows. If it was built elsewhere, copy
it into the distro's `boxes/` there, and run `make test` from an elevated MSYS2 or Cygwin shell
with `make`, `jq`, `shasum` and Vagrant on its `PATH`. `HYPERV_SWITCH` names
the virtual switch, which needs DHCP. Without it the test takes the only switch
there is, or "Default Switch", as the build on Windows does:

```bash
make test PROVIDERS=hyperv VERSION=2026.12.26 HYPERV_SWITCH="Default Switch"
```

Besides the usual checks, it checks that the VM is Generation 2 and that the
KVP daemon runs.

### Recording results

`scripts/test-results` runs the same tests and records the results, timings and
host in [`test-results/`](test-results/README.md), one file per `main` commit
and host:

```bash
scripts/test-results host macos-arm64-m1max-1   # once per machine
scripts/test-results run rockylinux test
scripts/test-results show                       # Markdown tables
```

### Testing example Vagrantfiles

`make test` checks the box itself. `make fixtures-test` is a separate set of
integration tests of how a user runs it: it writes an example Vagrantfile for
each provider and boot mode, boots each one this machine can run, and checks
that the guest came up in the mode the name claims (`/sys/firmware/efi` is
there for UEFI and absent for BIOS), that sudo works and the system is
healthy, and that it comes up again after `vagrant reload`. The VirtualBox
fixtures also check the default `/vagrant` shared folder. The Vagrantfiles
are test fixtures: generated into `<distro>/fixtures/` and not committed.

Gentoo, Rocky Linux and AlmaLinux have fixtures (`<distro>/scripts/fixtures`).
On amd64 every provider but Hyper-V has both modes, because the disks boot either way:
Gentoo's box is built hybrid BIOS/UEFI, and the Rocky Linux and AlmaLinux
disks are hybrid as in their GenericCloud images. arm64 is UEFI only.
Ubuntu and Debian have fixtures too, and their amd64 disks are hybrid as in
their cloud images.

| Fixture           | Provider        | Boot mode | Needs                                  |
|-------------------|-----------------|-----------|----------------------------------------|
| `qemu-bios`       | vagrant-qemu    | BIOS      | amd64; QEMU, the `vagrant-qemu` plugin |
| `qemu-uefi`       | vagrant-qemu    | UEFI      | QEMU, `vagrant-qemu`; edk2 firmware on amd64 |
| `libvirt-bios`    | vagrant-libvirt | BIOS      | amd64; Linux, libvirt, `vagrant-libvirt` |
| `libvirt-uefi`    | vagrant-libvirt | UEFI      | amd64; the above, plus OVMF firmware   |
| `virtualbox-bios` | VirtualBox      | BIOS      | amd64; VirtualBox                      |
| `virtualbox-uefi` | VirtualBox      | UEFI      | VirtualBox                             |
| `hyperv-uefi`     | Hyper-V         | UEFI      | amd64; Windows with Hyper-V, `PROVIDERS=hyperv` |
| `hyperv-smb`      | Hyper-V         | UEFI      | the above, plus a Windows account ([below](#the-smb-shared-folder-fixture)) |

```bash
cd rockylinux               # the distro directory
make fixtures-list          # which fixtures this machine can run, and why not
make fixtures               # write fixtures/<provider>-<mode>/Vagrantfile, run nothing
make fixtures-test          # boot, check, reload, check and destroy each
make fixtures-test FIXTURES="virtualbox-uefi"   # only some
```

- A fixture this machine can't run is skipped with the reason (no plugin, no
  Linux, no firmware, no box file for that provider), not failed. The run
  fails if any fixture fails, or if nothing could run.
- Each fixture has its own directory, because Vagrant keeps its state beside
  the Vagrantfile. To bring one up yourself:
  `cd fixtures/qemu-uefi && vagrant up --provider qemu`. Naming a fixture
  (`scripts/fixtures gen libvirt-uefi`) generates it even if this machine
  can't run it.
- The fixtures use the boxes in `boxes/` (through the local catalog that
  `make test` also builds), so build first. In `rockylinux/` and
  `almalinux/`, `make test`, the fixtures and `make publish` take the newest
  box in `boxes/` for this architecture, and stop with "run make build
  first" when there is none; `make build` dates a new box today. Pass
  `VERSION=` to pick another. In the other directories `VERSION` is today
  unless you pass it.
- Ubuntu builds only on macOS, but its fixtures also run on Linux with a box
  copied into `ubuntu/boxes/`:
  `make fixtures-test VERSION=2026.11.21 PROVIDERS=libvirt`. They cover the
  base box, not `VARIANT=docker`.
- The VirtualBox box ships set to UEFI; `virtualbox-bios` switches it to
  BIOS with `vb.customize ["modifyvm", :id, "--firmware", "bios"]`.
- UEFI firmware for qemu and libvirt comes from the same place as the build:
  Homebrew's QEMU on a Mac, the distro's OVMF on Linux; set `EFI_CODE=` and
  `EFI_VARS=` to override. On arm64, vagrant-qemu attaches the firmware itself.
- On Linux the libvirt fixtures need the `libvirt` group in your session
  (log in again after joining it, or `sg libvirt -c 'make fixtures-test'`);
  without it they are skipped.

#### The SMB shared folder fixture

`hyperv-smb` is `hyperv-uefi` with `/vagrant` turned on. It checks that
`/vagrant` is an SMB mount, that Windows and the guest each read a file the
other wrote, before and after `vagrant reload`, and that `vagrant destroy`
removes the Windows share. Vagrant on Windows has no NFS, so there is no NFS
fixture for Hyper-V.

It needs an elevated shell and a Windows account that can write to the
fixture's directory. Your own account works, but Vagrant sends its password
to the guest; to avoid that, make a throwaway one. In an elevated PowerShell,
from the distro directory, after
`make fixtures PROVIDERS=hyperv FIXTURES=hyperv-smb`:

```powershell
New-LocalUser hako-smb -Password (Read-Host -AsSecureString "Password")
icacls fixtures\hyperv-smb /grant "hako-smb:(OI)(CI)M"
```

Then, in MSYS2:

```bash
export HAKO_SMB_USERNAME=hako-smb
read -rs HAKO_SMB_PASSWORD && export HAKO_SMB_PASSWORD
make fixtures-test PROVIDERS=hyperv FIXTURES=hyperv-smb
```

Without the two variables the fixture is skipped. The generated Vagrantfile
names them and never holds the password. Remove the account when you are done
(`Remove-LocalUser hako-smb`).

**Sharing a folder can change Windows itself.** On Windows Server 2025, the
first share turned on the "File and Printer Sharing (Restrictive)" firewall
rules for the current network profile, on every network adapter, and
installed the File Server role, which adds the "File Server Remote
Management" rules for all profiles. Removing the share left all of it. This
is Windows' doing, for any Vagrant SMB folder: check it afterwards.

If mounting times out, check that TCP port 445 is open to the VM;
"Permission denied" means the account or its password was refused.

Status (`hyperv-smb`): passes on Windows Server 2025 for all five distros
(2026-12-26), with the Administrator account.

Status (Gentoo): on an x86 Linux host all four pass (2026-11-24). On an
Intel Mac `qemu-bios` and `qemu-uefi` passed before the GRUB text-terminal
change and have not been rerun since. The arm64 `qemu-uefi` fixture has not
been run.

## Publishing

```bash
make publish
```

1. Refuses any box of 2 GiB or more (GitHub's release asset limit).
2. Stops if `origin/main` has changes to `ubuntu-26.04.json` that this
   checkout doesn't have, so a stale catalog can't drop entries that another
   Mac published.
3. Creates the GitHub release `ubuntu-26.04-v<version>` if needed and
   uploads the boxes (`gh release upload --clobber`).
4. Adds this Mac's architecture to the version in `ubuntu-26.04.json`, with
   each provider's release URL
   (`https://github.com/darkn3rd/hako/releases/download/ubuntu-26.04-v<version>/...`)
   and sha256 checksum. Entries for the other architecture are kept. This
   comes after the upload, so a failed or interrupted upload leaves the
   catalog untouched; run `make publish` again to finish.
5. Rewrites the release notes with `../scripts/release-notes.sh`, listing every
   architecture and provider now in the release.

Then commit and push `ubuntu-26.04.json`: GitHub Pages serves it from the
`main` branch at `https://darkn3rd.github.io/hako/ubuntu-26.04.json`.
Vagrant only reads a remote catalog served as `application/json`, so use the
Pages URL, not `raw.githubusercontent.com` (served as `text/plain`) or a
release asset (served as `application/octet-stream`); with those, Vagrant
tries to unpack the JSON as a box. Release tags are per box (`ubuntu-26.04-v<version>`) so other
distributions can share this repository.

A rebuild changes the checksums, so publish the boxes you tested: `make
publish` rewrites the catalog entries from the files in `boxes/`.

To publish a box built on another day, pass its version:
`make publish VERSION=2026.11.10`.

### Publishing both architectures

arm64 and amd64 boxes come from two Macs but go into one version, one release
and one catalog. Use the same `VERSION` on both, since it otherwise defaults
to the day each Mac builds:

1. On the Apple Silicon Mac:

   ```bash
   make build test VERSION=2026.11.21
   make publish VERSION=2026.11.21
   git commit -am "Publish hako/ubuntu-26.04 2026.11.21 (arm64)" && git push
   ```

2. On the Intel Mac, pull the catalog first, then do the same:

   ```bash
   git pull
   make build test VERSION=2026.11.21
   make publish VERSION=2026.11.21
   git commit -am "Publish hako/ubuntu-26.04 2026.11.21 (amd64)" && git push
   ```

Either Mac can go first. Each one tests only its own architecture, and
`make publish` refuses to run on a checkout that's missing the other Mac's
catalog changes.

## Ubuntu with Docker (vz)

`hako/ubuntu-26.04-docker` is a Docker host for Apple's Virtualization
framework, through the [vagrant-vz](https://github.com/darkn3rd/vagrant-vz)
provider: the role colima's VM plays, as a Vagrant box. It is
`hako/ubuntu-26.04` with Docker added, built from the same `ubuntu/`
directory, and is only published as a `vz` box (the base boxes stay
`libvirt` and `virtualbox`).

What the Docker layer adds (`ubuntu/scripts/docker.sh`,
`ubuntu/files/docker/`):

- Docker CE, containerd, buildx and compose from Docker's apt repository,
  enabled at boot; `vagrant` is in the `docker` group.
- sshd allows socket and TCP forwarding, so the host can reach the engine
  over SSH, as colima does:
  `ssh -L /tmp/docker.sock:/var/run/docker.sock ...`, then
  `DOCKER_HOST=unix:///tmp/docker.sock`.
- `hako-rosetta.service`: when the VM has Rosetta (Apple Silicon), mounts it
  and registers it with binfmt_misc, so `--platform linux/amd64` containers
  run without emulation. The box's Vagrantfile sets `vz.rosetta = true` on
  Apple Silicon hosts.
- `hako-growpart.service`: grows the root partition and filesystem at boot
  when the disk was made larger (`vz.disk_size`), since cloud-init does not
  run without a seed.

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "hako/ubuntu-26.04-docker"
  config.vm.box_url = "https://darkn3rd.github.io/hako/ubuntu-26.04-docker.json"
  config.vm.provider "vz" do |vz|
    vz.cpus = 4
    vz.memory = 4096
  end
end
```

### Building

The Docker layer starts from the finished libvirt image of the same
`VERSION`, so build that first. From `ubuntu/`:

```bash
make build-libvirt                 # hako/ubuntu-26.04, if not built today
make build VARIANT=docker          # Docker layer, then the vz box
make test VARIANT=docker
make publish VARIANT=docker        # release ubuntu-26.04-docker-v<version>
```

`VARIANT=docker` boots the base image with Packer (no cloud-init seed: the
base box already has the vagrant user, DHCP and per-VM SSH host keys), runs
`scripts/docker.sh` and `scripts/cleanup.sh`, and converts the result to a
raw disk in a vz box (`scripts/make-vz-box.sh`). The catalog is
`ubuntu-26.04-docker.json`.

`make test VARIANT=docker` boots the vz box and, besides the usual checks,
checks the virtiofs synced folder, an amd64 container under Rosetta, and the
Docker API over a forwarded socket. It needs vfkit (`brew install vfkit`) and
the vagrant-vz plugin, and must run from a terminal with macOS Local Network
access: the VM is on macOS's NAT network (192.168.64.0/24), and a process
without that permission gets "No route to host".

## Arch Linux

`archlinux/` builds `hako/archlinux` the same way, from the official
[arch-boxes](https://gitlab.archlinux.org/archlinux/arch-boxes) cloud image
(`Arch-Linux-x86_64-cloudimg.qcow2`, which ships cloud-init like Ubuntu's).
The differences:

- **amd64 only.** Arch Linux publishes no arm64 cloud image (Arch Linux ARM
  is a separate project), so the Makefile stops on an arm64 host. Build on an
  Intel Mac (HVF) or an x86 Linux host (KVM; `ACCEL` is picked from `uname -s`).
- **No OS version.** Arch is a rolling release: the box is `hako/archlinux`,
  the date version is the package snapshot, and release tags are
  `archlinux-v<version>`.
- **Networking** is one systemd-networkd file,
  `/etc/systemd/network/99-hako-ethernet.network` (DHCP on any `e*` NIC),
  instead of netplan. It sorts last, so per-NIC files from Vagrant or a
  cloud-init seed win for their NIC.
- **No kernel cleanup.** pacman replaces the kernel in place; the build still
  reboots once so the box is checked to boot the upgraded kernel.
- **VirtualBox** support comes from `virtualbox-guest-utils-nox`: the Arch
  kernel already has `vboxguest`/`vboxsf`, so there are no build tools or
  headers in the box and nothing to rebuild on kernel upgrades.
- **Docker** is tested the same way; the test VM installs it with
  `pacman -S docker`.
- **pacman keyring** keeps only the public packager keys at cleanup; each
  VM's first boot, in `hako-pacman-init.service`, creates its own master key
  and signs the trusted keys with it, so VMs don't share a master key. The
  keys are imported at build time because importing them is the slow part of
  first boot. (The
  image's own `pacman-init.service` needs a systemd "first boot", which hako
  boxes don't have: they ship an empty `/etc/machine-id`, as the Ubuntu box
  does.)
- **initramfs without autodetect**, as arch-boxes builds it, so a kernel
  upgrade during the build doesn't drop the SATA drivers the VirtualBox box
  boots from.

```bash
cd archlinux && make                    # build, then test (or from the root: make archlinux-all)
make archlinux-publish
```

On an x86 Linux host the build uses KVM and the distro's OVMF firmware
(found automatically; override with `EFI_CODE=... EFI_VARS=...`), and
`make test` boots the libvirt box with vagrant-libvirt instead of
vagrant-qemu. You need `xorriso` (for the build's cloud-init CD), `ovmf`,
access to `/dev/kvm` and to libvirt (the `kvm` and `libvirt` groups; log in
again after adding them). The VirtualBox box is built only when
`VBoxManage` is installed, so on a host without it `make` builds and tests
just the libvirt box:

```bash
sudo apt-get install xorriso ovmf        # Debian/Ubuntu
cd archlinux && make
```

`make build` runs a quick preflight check first and lists anything missing.
`mise run deps` installs these on Debian/Ubuntu, Arch and Fedora, and
`mise run doctor` checks more (Vagrant, libvirt access, plugins); see
[Setting up with mise](#setting-up-with-mise).

## Gentoo

`gentoo/` builds `hako/gentoo` (arm64 and amd64, libvirt and VirtualBox) from Gentoo's
official weekly cloud-init disk image. **See [gentoo/README.md](gentoo/README.md)**
for how to use it, how it differs from the Ubuntu box, and how to build it.
In short:

- The amd64 box is **hybrid BIOS/UEFI**: vagrant-libvirt and vagrant-qemu
  boot x86_64 guests with BIOS by default, and the box also boots with UEFI
  when the provider is configured for it. arm64 boots with UEFI only.
- It builds on every host platform (macOS and Linux, arm64 and amd64).
- The VirtualBox box swaps the image's kernel for the prebuilt
  `gentoo-kernel-bin`, which has a build tree, and builds the Guest
  Additions from Portage against it, so `/vagrant` is a vboxsf shared folder
  on arm64 as well as amd64.
- Packages are not upgraded at build time (that would compile from source),
  but `emerge` uses Gentoo's binary package host by default.

```bash
cd gentoo && make                       # build, then test (or from the root: make gentoo-all)
```

## Rocky Linux

`rockylinux/` builds `hako/rockylinux-10` from Rocky Linux's official
GenericCloud Base image (`Rocky-10-GenericCloud-Base-10.x-<date>.<arch>.qcow2`:
XFS, GRUB with BLS, NetworkManager, SELinux enforcing, cloud-init), for the
same providers as Ubuntu. The differences:

- **arm64 and amd64, on a Mac or a Linux host.** As for Gentoo, the Makefile
  picks HVF or KVM and the firmware for the host. A Mac builds both providers
  by default; Linux builds `virtualbox` only when VirtualBox is installed.
- **x86-64-v3 for amd64.** Rocky 10's x86_64 build needs a Haswell-or-newer
  CPU (AVX2), on the build host and wherever the box runs.
- **Image lookup.** `make build` takes the newest dated image and its
  checksum from Rocky's mirror (`scripts/cloud-image.sh`), so the box records
  the point release it came from in `/etc/hako-release`. Pin one with
  `CLOUD_IMAGE_URL=... CLOUD_IMAGE_CHECKSUM=sha256:...`.
- **Upgraded at build time** with `dnf upgrade`, then rebooted so only the
  running kernel is kept.
- **Ready for Docker** with `kernel-modules-extra` installed: the cloud image
  has only `kernel-modules-core`, and `br_netfilter`, `nft_compat` and the
  iptables modules Docker loads are in `-extra`.
- **Networking** has no profile files at all: NetworkManager brings up every
  ethernet NIC with DHCP on its own ("Wired connection N"), and a profile
  Vagrant or a cloud-init seed adds takes over its NIC. The build removes
  the profile cloud-init wrote, which was tied to the build VM's MAC address.
- **Faster boot.** kdump is disabled (it reserved up to 256 MB of RAM), GRUB
  doesn't wait, `rngd` is removed, and the box's Vagrantfile gives
  vagrant-qemu and vagrant-libvirt VMs a virtio RNG. Without one, the kernel
  gathered boot entropy for about 6 s under HVF, doubling the boot time. A
  Vagrantfile that sets its own `extra_qemu_args` replaces the box's.
- **SSH host keys** are regenerated per VM by Rocky's own
  `sshd-keygen@.service`; no hako unit is needed.
- **VirtualBox:** RHEL kernels have no `vboxguest`/`vboxsf`, so, as for
  Ubuntu, the Guest Additions are built from the ISO; `gcc`, `make` and
  `kernel-devel` stay installed for rebuilds after kernel updates.
- **Docker** is tested the same way; the test VM installs Docker CE from
  Docker's CentOS/RHEL repository.

Measured on Apple Silicon (arm64): boot ~5-6 s and `vagrant up` ~20 s with
vagrant-qemu; boot ~8 s and `vagrant up` ~34 s with VirtualBox. Box files are
about 0.6 GB (libvirt) and 0.9 GB (virtualbox, which keeps the compiler and
kernel headers for the Guest Additions).

```bash
cd rockylinux && make                   # build, then test (or from the root: make rockylinux-all)
make rockylinux-publish
```

## AlmaLinux

`almalinux/` builds `hako/almalinux-10` from AlmaLinux's official
GenericCloud image (`AlmaLinux-10-GenericCloud-10.x-<date>.<arch>.qcow2`, XFS
root) from [repo.almalinux.org](https://repo.almalinux.org/almalinux/), the
same way as the [Rocky Linux](#rocky-linux) box: both are RHEL 10 rebuilds,
so everything listed there applies (`kernel-modules-extra` for Docker, no
NetworkManager profiles, kdump and `rngd` off, Guest Additions built from the
ISO, the newest dated image recorded in `/etc/hako-release`). The
differences:

- **x86-64-v2 option for amd64.** AlmaLinux also builds for x86-64-v2, for
  x86 CPUs older than Haswell (no AVX2), which Rocky Linux and RHEL 10 don't
  support. The default amd64 box uses the v3 image, as RHEL does;
  `make build X86_LEVEL=v2` builds from the v2 image instead (only on the
  host where the box will run; it isn't published).
- **The virtio RNG matters even more:** without it, AlmaLinux took 13 s to
  boot under HVF, waiting for boot entropy; with it, under 5 s.
- **A smaller image:** the libvirt box is about 0.4 GB (Rocky's is 0.6 GB).

Measured on Apple Silicon (arm64): boot ~4.5-5 s and `vagrant up` ~20 s with
vagrant-qemu; boot ~11 s and `vagrant up` ~32 s with VirtualBox, which has no
virtio RNG to offer, so the entropy wait is back. Box files are about 0.4 GB
(libvirt) and 0.6 GB (virtualbox).

```bash
cd almalinux && make                    # build, then test (or from the root: make almalinux-all)
make almalinux-publish
```

## Debian

`debian/` builds `hako/debian-13` (trixie) from Debian's official "generic"
cloud image (`debian-13-generic-<arch>-<date>-<n>.qcow2`, from the dated
build directories on cloud.debian.org). See [`debian/README.md`](debian/README.md)
for an overview of Debian and the challenges met building the box. The
differences from the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes. `make build` looks up the newest dated image and its
  SHA-512 (`scripts/cloud-image.sh`); the box records the image it came from
  in `/etc/hako-release`.
- **The "generic" image**, not "genericcloud": it has Debian's full kernel,
  with the AHCI and VirtualBox drivers the VirtualBox box needs.
- **Packages are upgraded** at build time (`apt-get dist-upgrade`); the VM
  then reboots, and only the running kernel is kept (the `linux-image-<arch>`
  metapackage stays, so kernel updates still arrive).
- **Networking** is one systemd-networkd file matching every ethernet NIC
  by name, as in the Arch and Gentoo boxes. The image's netplan file only
  described the build NIC, so it is removed; netplan itself stays for
  cloud-init to use when a VM has a seed.
- **SSH host keys** are made on each VM's first boot by a small unit (the
  image leaves that to cloud-init, which stays off without a seed).
- **VirtualBox**: the Guest Additions are built from the ISO against the
  kernel headers (dkms rebuilds them for new kernels).
- **No background apt runs** (`apt-daily*` timers off), and the GRUB menu
  timeout is 0.
- **GRUB on the text console and serial**, not the image's
  `gfxterm serial`. vagrant-qemu starts QEMU with no video adapter
  (`-vga none`), and under BIOS GRUB's video setup for gfxterm then resets
  the VM: it reboots in a loop, and `qemu-bios` times out waiting for the
  boot.
- **Containers**: `make test` runs Moby's `check-config.sh` and loads
  Docker's kernel modules; Docker itself is not installed.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) boot 2.3 s,
`vagrant up` 19 s, box 0.34 GB; VirtualBox boot 5.1 s, `vagrant up` 25 s,
box 0.47 GB.

```bash
cd debian && make                       # build, then test (or from the root: make debian-all)
make debian-publish
```

From `debian/`, run `make fixtures-test` to boot the example Vagrantfiles
against locally built boxes. Use the same `VERSION` and `PROVIDERS` as the
build, and run `make fixtures-list` to see which fixtures can run on the host.
Each fixture checks the boot mode, passwordless sudo and systemd health before
and after a reload. VirtualBox fixtures also check the shared folder. The
runner destroys the VMs and keeps the logs under `debian/fixtures/`.

```bash
make -C debian fixtures-test
make debian-fixtures-test FIXTURES=virtualbox-uefi PROVIDERS=virtualbox
```

## Fedora

`fedora/` builds `hako/fedora-45` from Fedora's official Cloud Base Generic
image (`Fedora-Cloud-Base-Generic-45-<compose>.<arch>.qcow2`: Btrfs root,
NetworkManager, SELinux enforcing). See [`fedora/README.md`](fedora/README.md)
for what was tested and the challenges met building the box. The
differences from the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes. `make build` reads the image name and its SHA-256 from
  the release's directory listing and CHECKSUM file
  (`scripts/cloud-image.sh`); the box records the image in
  `/etc/hako-release`.
- **Packages are upgraded** at build time (`dnf upgrade`); the VM then
  reboots, and only the running kernel is kept.
- **Container-ready kernel modules:** the cloud image has only
  `kernel-core` and `kernel-modules-core`; `kernel-modules` and
  `kernel-modules-extra` add the netfilter modules Docker loads.
- **Networking:** no NetworkManager profiles in the box. NetworkManager
  brings up every ethernet NIC with DHCP by itself, and a profile Vagrant
  adds for a NIC takes over that NIC.
- **cloud-init stays off without a seed** (`ds-identify.cfg`), and the GRUB
  menu timeout is 0. The box Vagrantfile adds a virtio RNG.
- **VirtualBox**: the Guest Additions are built from the ISO against
  `kernel-devel` (Fedora's kernel has the guest modules only on x86, and the
  ISO's match the installed VirtualBox).
- **Containers**: `make test` runs Moby's `check-config.sh` and loads
  Docker's kernel modules; Docker itself is not installed.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) boot 5.3 s,
`vagrant up` 22 s, box 0.78 GB; VirtualBox boot 4.3 s,
`vagrant up` 104 s (most of it adding the box), box 1.2 GB.

```bash
cd fedora && make                       # build, then test (or from the root: make fedora-all)
make fedora-publish
```

## Alpine Linux

`alpine/` builds `hako/alpine-3.24` from Alpine's official cloud-init image
(`alpine-3.24.<n>-<arch>-cloudinit-r<n>.qcow2`: OpenRC, the `linux-virt`
kernel, Limine boot loader). See [`alpine/README.md`](alpine/README.md) for what
was tested and the challenges met building the box. The differences from
the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes. `make build` looks up the newest point release and image
  revision of the branch and its SHA-512 (`scripts/cloud-image.sh`); the box
  records the image it came from in `/etc/hako-release`.
- **Tiny:** the libvirt box is about 0.13 GB, the VirtualBox box 0.09 GB.
- **sudo and bash** are added (the image has only `doas`): Vagrant runs
  `sudo -E -H` and logs in with bash. The build seed's `doas` rule is removed.
- **Packages are upgraded** at build time (`apk upgrade --available`).
- **Networking** is `/etc/network/interfaces` with DHCP on `eth0` (Alpine
  names NICs `eth0`, `eth1`, ... in probe order); the file cloud-init wrote
  for the build is replaced.
- **cloud-init stays off without a seed** (`ds-identify.cfg`), as on the
  other boxes; SSH host keys are made by the sshd init script on each VM's
  first boot. The Limine menu timeout is 0.
- **VirtualBox shared folders:** mainline Linux builds the VirtualBox guest
  modules (`vboxguest`, `vboxsf`) only for x86, and the Guest Additions
  installer needs glibc. On amd64 the kernel's modules mount the shared
  folder and Alpine's `virtualbox-guest-additions` package adds VBoxService
  (its `mount.vboxsf` helper is removed: it ignores Vagrant's `uid`/`gid`
  options, which left `/vagrant` readable only by root); on arm64 the box's
  Vagrantfile uses an rsync shared folder instead.
- **Boot time** is measured from kernel start to sshd's start (OpenRC has
  no `systemd-analyze`).
- **Containers**: `make test` runs Moby's `check-config.sh` and loads
  Docker's kernel modules; Docker itself is not installed. Alpine's x86_64
  kernels leave out the legacy iptables tables (`CONFIG_IP_NF_FILTER`,
  `CONFIG_IP_NF_NAT`, ...) that `check-config.sh` requires, so on amd64 the
  test allows only those to be missing and loads the nf_tables modules
  instead: Alpine's iptables is iptables-nft, and Docker 29 runs
  containers, publishes ports and makes user networks on the amd64 box that
  way.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) kernel to sshd
8.5 s, `vagrant up` 18 s, box 0.13 GB; VirtualBox kernel to sshd
6.8 s, `vagrant up` 22 s, box 0.09 GB.

```bash
cd alpine && make                       # build, then test (or from the root: make alpine-all)
make alpine-publish
```

## FreeBSD

`freebsd/` builds `hako/freebsd-15.1` from FreeBSD's official
BASIC-CLOUDINIT VM image (UFS), whose `nuageinit` reads the NoCloud seed.
See [`freebsd/README.md`](freebsd/README.md) for what was tested and the
challenges met building the box. The differences from the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes.
- **The image is xz-compressed**, which Packer cannot read: `make build`
  checks the download against the release's `CHECKSUM.SHA256` and unpacks it
  for each build (see [Source images](#source-images)). `xz` is needed on the
  host (`mise run deps` installs it).
- **Updated at build time:** the base system with `pkg` (FreeBSD 15 installs
  it as packages) or `freebsd-update`, and packages with `pkg upgrade`; the
  VM then reboots into the updated system.
- **sudo** comes from packages (Vagrant needs it), and **sh** is the login
  shell: the box Vagrantfile sets `config.ssh.shell = "sh"`.
- **Shared folders use rsync** (set in the box Vagrantfile): Vagrant cannot
  mount VirtualBox shared folders in a FreeBSD guest. rsync is in the box.
- **Networking:** DHCP on every NIC (`ifconfig_DEFAULT`), in the background.
  The VirtualBox VM has an Intel 82540EM NIC (`em0`): FreeBSD attaches no
  driver to VirtualBox's virtio NIC on Arm.
- **VirtualBox guest support:** VBoxService from
  `virtualbox-ose-additions-nox11` on amd64 (it is not built for arm64).
  The amd64 VirtualBox box also sets `hw.efi.poweroff="0"`: under
  VirtualBox's x86 UEFI firmware FreeBSD's EFI power-off call never returns,
  so `shutdown -p` (and `vagrant halt`) hung; ACPI power-off works.
- **Per-VM identity:** SSH host keys and the host id are made on each VM's
  first boot. No boot menu wait (`autoboot_delay=0`).
- **Boot time** is measured from `kern.boottime` to sshd's start. FreeBSD
  is not Linux, so there is no container check.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) boot to sshd
4.0 s, `vagrant up` 20 s, box 0.90 GB; VirtualBox boot to sshd
6.0 s, `vagrant up` 26 s, box 0.87 GB.

```bash
cd freebsd && make                      # build, then test (or from the root: make freebsd-all)
make freebsd-publish
```

## NixOS

`nixos/` builds `hako/nixos-26.05`, installed from the `nixos-26.05`
channel. See [`nixos/README.md`](nixos/README.md) for what was tested and
the challenges met building the box. NixOS publishes no cloud image, so the
build has two steps:

1. **Install** (`make build-installer`): a helper VM booted from Debian's
   generic cloud image, with a second empty disk, installs NixOS onto that
   disk with the official tools (Debian's Nix package, the channel,
   `nixos-install-tools`, `nixos-generate-config`, `nixos-install`), as the
   NixOS manual describes for installing from another Linux distribution.
2. **Box** (`make build-libvirt`): Packer boots that disk on its own, checks
   it and cleans it up; it becomes the libvirt box. The VirtualBox box is
   made from it, as for the other distros.

The differences from the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes.
- **Configured declaratively:** `/etc/nixos/configuration.nix` (from
  [`nixos/nixos/configuration.nix`](nixos/nixos/configuration.nix)) holds the
  vagrant user, sshd, systemd-networkd with DHCP on every NIC, and the boot
  loader at the removable-media path with no menu wait. Change it in a
  VM and run `sudo nixos-rebuild switch`. It imports `vagrant.nix` when
  Vagrant writes one (host name, private networks).
- **Hybrid BIOS/UEFI on amd64:** vagrant-libvirt and vagrant-qemu boot
  x86_64 guests with BIOS unless the Vagrantfile sets UEFI firmware, so on
  amd64 the box uses GRUB instead of systemd-boot. NixOS installs it for
  EFI only (`device = "nodev"`) and writes `/boot/grub/grub.cfg` on every
  rebuild; GRUB's BIOS core image, installed once at build time into a
  1 MiB BIOS boot partition, reads the same file. So both modes follow
  every generation, and nothing depends on the disk's device name (`vda`
  under QEMU, `sda` under VirtualBox). arm64 is UEFI only, with
  systemd-boot.
- **The channel is in the box** (`nix-channel --list`), so `nixos-rebuild`
  and Vagrant's NixOS guest support work. One system generation ships.
- **No `/etc/bash_logout` title reset:** NixOS's prints a terminal-title
  escape when a login shell exits, which breaks Vagrant's parsing of its own
  commands' output on `vagrant up`.
- **VirtualBox:** on amd64 the box enables
  `virtualisation.virtualbox.guest` (in `/etc/nixos/hako-provider.nix`),
  with the kernel's own modules (`use3rdPartyModules = false`; see
  [virtualbox](#virtualbox));
  Linux has no VirtualBox guest modules on arm64, so there the box
  Vagrantfile uses an rsync shared folder.
- **Kernel:** the 6.12 LTS kernel (`linuxPackages_6_12`, from NixOS's
  binary cache). NixOS's default and latest kernels leave out the legacy
  iptables tables Docker's `check-config.sh` requires.
- **No cloud-init.** The box needs no seed; configuration belongs in
  `configuration.nix`.
- **Containers**: `make test` runs Moby's `check-config.sh` and loads
  Docker's kernel modules; Docker itself is not installed.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) boot 5.5 s,
`vagrant up` 20 s, box 0.70 GB; VirtualBox boot 4.5 s,
`vagrant up` 25 s, box 0.67 GB. Boot time is kernel, initrd and
userspace: systemd-boot (arm64) also reports the firmware's time, which
GRUB-booted boxes never count.

```bash
cd nixos && make                        # build, then test (or from the root: make nixos-all)
make nixos-publish
```

## EndeavourOS

`endeavouros/` builds `hako/endeavouros`. EndeavourOS has no cloud image
(its ISO boots a graphical installer), but it is Arch Linux plus its own
repository and tools, and EndeavourOS ARM is installed that way on top of
Arch Linux ARM. See [`endeavouros/README.md`](endeavouros/README.md) for
what was tested and the challenges met building the box. The build does the
same in two steps:

1. **Install** (`make build-installer`): a helper VM booted from Debian's
   generic cloud image, with a second empty disk, unpacks an Arch root file
   system onto it (Arch's bootstrap tarball on amd64, its SHA-256 from the
   mirror over HTTPS; Arch Linux ARM's generic aarch64 tarball on arm64, its
   signature checked against the Arch Linux ARM build key) and, in a chroot,
   installs the base system, kernel, sshd, sudo, systemd-boot and the
   vagrant user, then adds the `[endeavouros]` repository (its keyring and
   mirror list) and the EndeavourOS tools: `eos-hooks` (which brands
   os-release), `eos-update`, `eos-rankmirrors` and `yay`.
2. **Box** (`make build-libvirt`): Packer boots that disk on its own, checks
   it and cleans it up; it becomes the libvirt box. The VirtualBox box is
   made from it.

The differences from the Ubuntu box:

- **arm64 and amd64**, one box name, each built natively, with libvirt and
  VirtualBox boxes.
- **No OS version.** EndeavourOS is a rolling release: the box is
  `hako/endeavouros`, the date version is the snapshot, and release tags are
  `endeavouros-v<version>`. `/etc/hako-release` records the root file system
  it came from.
- **As in the Arch box:** one systemd-networkd file for every NIC, a generic
  initramfs (no autodetect hook), SSH host keys and a pacman master key made
  on each VM's first boot (the box ships only the public Arch or Arch Linux
  ARM and EndeavourOS keys).
- **systemd-boot** at the removable-media path, with no menu wait, as on a
  UEFI EndeavourOS install; mkinitcpio rather than dracut. Boots to
  `multi-user.target`.
- **Hybrid BIOS/UEFI on amd64:** vagrant-libvirt and vagrant-qemu boot
  x86_64 guests with BIOS unless the Vagrantfile sets UEFI firmware, so the
  amd64 disk also has a 1 MiB BIOS boot partition with GRUB (`i386-pc`).
  Its fixed `grub.cfg` boots the same `/vmlinuz-linux` and
  `/initramfs-linux.img` as the systemd-boot entry, names that kernel
  upgrades keep. UEFI boots with systemd-boot; arm64 is UEFI only.
- **Kernel:** Arch's `linux` on amd64; on arm64, Arch Linux ARM's generic
  `linux-aarch64`, kept with `IgnorePkg`. EndeavourOS ARM's own
  `linux-eos-arm` (made for its supported boards) would replace it, and it
  leaves out the legacy iptables tables Docker's `check-config.sh` requires.
- **No desktop:** none of EndeavourOS's desktop, theme or welcome packages.
- **VirtualBox:** on amd64 the Arch kernel has the guest modules and
  `virtualbox-guest-utils-nox` adds VBoxService; on arm64 the box
  Vagrantfile uses an rsync shared folder.
- **No cloud-init** in the box.
- **Containers**: `make test` runs Moby's `check-config.sh` and loads
  Docker's kernel modules; Docker itself is not installed.

Measured on Apple Silicon (arm64): libvirt (vagrant-qemu) boot 9.8 s,
`vagrant up` 21 s, box 0.99 GB; VirtualBox boot 8.8 s, `vagrant up` 26 s,
box 0.94 GB. Boot time is kernel, initrd and userspace: systemd-boot also
reports the firmware's ~5 s, which GRUB-booted boxes never count. About 5 s
of it is creating the per-VM pacman keyring on first boot.

```bash
cd endeavouros && make                  # build, then test (or from the root: make endeavouros-all)
make endeavouros-publish
```

## Layout

```
Makefile               forwards <distro>-<target> to the distro directory
ubuntu-26.04.json      Ubuntu box catalog (committed, served by GitHub Pages)
archlinux.json         Arch Linux box catalog (created by the first publish)
gentoo.json            Gentoo box catalog (created by the first publish)
rockylinux-10.json     Rocky Linux box catalog (created by the first publish)
almalinux-10.json      AlmaLinux box catalog (created by the first publish)
debian-13.json         Debian box catalog (created by the first publish)
fedora-45.json         Fedora box catalog (created by the first publish)
alpine-3.24.json       Alpine Linux box catalog (created by the first publish)
freebsd-15.1.json      FreeBSD box catalog (created by the first publish)
nixos-26.05.json       NixOS box catalog (created by the first publish)
endeavouros.json       EndeavourOS box catalog (created by the first publish)
ubuntu/                Ubuntu 26.04 box
archlinux/             Arch Linux box (same layout as ubuntu/)
gentoo/                Gentoo box (same layout; own README.md)
rockylinux/            Rocky Linux 10 box (same layout)
almalinux/             AlmaLinux 10 box (same layout)
debian/                Debian 13 box (same layout)
fedora/                Fedora 45 box (same layout)
alpine/                Alpine Linux 3.24 box (same layout)
freebsd/               FreeBSD 15.1 box (same layout)
nixos/                 NixOS 26.05 box (same layout, plus nixos/ with the
                       box's configuration.nix)
endeavouros/           EndeavourOS box (same layout)
scripts/               shared by every distro: fetch-source.sh (downloads and
                       keeps the source images; test-fetch-source.sh tests
                       it), catalog.sh and release-notes.sh
                       (make test and make publish), doctor-lib.sh and
                       install-deps-lib.sh (each distro's scripts/doctor and
                       scripts/install-deps), vbox-guest-additions.sh
                       (VirtualBox boxes built from the ISO), and the
                       Hyper-V box's
                       hyperv-guest.sh, make-hyperv-box.sh,
                       hyperv-test-lib.sh, and for building it on Windows
                       hyperv-disk.sh and hyperv-network.ps1, and the WSL2 box's
                       wsl2-rootfs.sh and make-wsl2-box.sh; and
                       require-sh.mk, included by every Makefile. Also
                       test-results, which runs and records the tests
test-results/          test results and timings per main commit and host
third_party/moby/      Moby's check-config.sh, run by every test script

Inside each distro directory:
  Makefile             build / test / publish
  mise.toml            tools (packer, jq, gh) and tasks: deps, doctor, and
                       build/test/publish calling make
  packer/              Packer templates (qemu + virtualbox-ovf sources; hyperv.pkr.hcl);
                       Gentoo's hyperv-iso/ builds the Hyper-V box on Windows
  cloud-init/          NoCloud seed used only during the libvirt build
  files/               network, cloud-init and systemd files put in the box
  scripts/             provisioning, OVF, test helpers; doctor, install-deps
                       and requirements.sh (mise tasks)
  vagrantfiles/box.rb  Vagrantfile embedded in the boxes
  fixtures/            Ubuntu, Debian, Gentoo, Rocky Linux and AlmaLinux:
                       generated example Vagrantfiles per provider and boot mode
                       (scripts/fixtures; not committed)
```

## Roadmap

Planned, not implemented yet. amd64 builds on an Intel Mac, with `libvirt`
and `virtualbox`, are done and tested, and both architectures publish into
one version (see [Publishing both architectures](#publishing-both-architectures)).

A hako box file is about 700 MB (bento's are 2.6-3.7 GB), which is why GitHub
Releases, with its 2 GiB-per-asset limit, works as the download host.

1. **amd64 on x86 Linux hosts with KVM, or GitHub Actions Ubuntu
   runners.** The `ARCH` plumbing (cloud image, QEMU binary and machine
   type, EDK2 firmware, VirtualBox platform) exists; what is left is the
   `kvm` accelerator (`-var accelerator=kvm`) and Linux firmware paths.
   Never emulate: each architecture is built on a host of its own.
2. **A `qemu` catalog entry** pointing at the same libvirt box file, as bento
   does, so vagrant-qemu users get a direct provider match.
3. **Hyper-V (amd64): publish the boxes.** The build exists for
   Ubuntu, Debian, Rocky Linux, AlmaLinux and Gentoo (see
   [Hyper-V](#hyper-v)), and each box passed `make test PROVIDERS=hyperv` on
   Windows Server 2025. Gentoo's is published; the other four are left. The
   other distros, and Hyper-V on Windows on ARM (arm64), are later options.
   Only Gentoo's can be built on Windows so far.

4. **Optional: register `hako/ubuntu-26.04` on the HCP Vagrant Registry**
   (free for public boxes), with provider URLs pointing at the GitHub
   release assets, so `config.vm.box = "hako/ubuntu-26.04"` works without
   `box_url`.
5. **Later providers:** `parallels`, `vmware_desktop`, `utm`.

## License

Apache-2.0, see [LICENSE](LICENSE).
