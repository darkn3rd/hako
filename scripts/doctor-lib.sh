# Shared checks for each distro's scripts/doctor (mise run doctor): can this
# machine build and test that distro's boxes? Read-only: it reports problems and prints the
# commands that fix them, for the platform it runs on (macOS on Apple
# Silicon or Intel, Debian/Ubuntu, Arch, Fedora, and MSYS2 or Cygwin on
# Windows for the WSL2 and Hyper-V boxes; WSL is recognised too).
#
# A distro's scripts/doctor sources its requirements.sh, which sets these,
# then this file, and calls doctor_main:
#
#   DISTRO      directory name, e.g. gentoo
#   BOX         box name, e.g. hako/gentoo
#   SUPPORTED   host platforms the distro builds on: macos/arm64 macos/amd64
#               linux/arm64 linux/amd64
#   VIRTUALBOX  required (the default PROVIDERS builds it), optional (built
#               only when VBoxManage is installed) or none (libvirt only)
#   VIRTUALBOX_MIN, VIRTUALBOX_MIN_WHY
#               (optional) the oldest VirtualBox the box builds with, and
#               why; 7.1 when unset
#   EXTRA_TOOLS more commands the build needs, e.g. curl
#   VZ          optional (make ... VARIANT=docker builds and tests a vz box
#               with vagrant-vz and vfkit) or none (the default)
#   HYPERV      optional (PROVIDERS=hyperv builds a Hyper-V box, amd64 only)
#               or none (the default)
#   HYPERV_ON_WINDOWS
#               yes (that box can be built on Windows too) or no (the default:
#               Windows only tests it)
#   WSL2        optional (PROVIDERS=wsl2 builds a WSL2 box) or none (the default)
#
# PROVIDERS from the environment overrides what is checked, as it does for
# make build: PROVIDERS=libvirt skips VirtualBox. On Windows it is wsl2 by
# default, where the distro has that box. VARIANT=docker makes the vz checks
# errors instead of warnings.
#
# Exit status is 1 if any check fails; warnings do not fail it.
#
# For trying the advice for another platform, DOCTOR_UNAME_S, DOCTOR_UNAME_M
# and DOCTOR_OS_RELEASE (a file in /etc/os-release format) stand in for
# uname -s, uname -m and /etc/os-release. Only the platform and the advice
# change; the tool checks still look at this machine. DOCTOR_WINDOWS stands in
# for what windows_state prints.

set -u -o pipefail

# Colour the marks and section headings only on a terminal, and never when
# NO_COLOR is set. Warnings are orange where the terminal has 256 colours,
# else yellow.
GREEN="" RED="" ORANGE="" HEADING="" RESET=""
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  GREEN=$'\033[32m' RED=$'\033[31m' HEADING=$'\033[1;36m' RESET=$'\033[0m'
  if [ "$(tput colors 2>/dev/null || echo 8)" -ge 256 ]; then
    ORANGE=$'\033[38;5;214m'
  else
    ORANGE=$'\033[33m'
  fi
fi

ERRORS=0 WARNINGS=0 FIXES=()
ok()   { printf '  %s✓%s %s\n' "$GREEN" "$RESET" "$1"; }
warn() { printf '  %s⚠%s %s\n' "$ORANGE" "$RESET" "$1"; WARNINGS=$((WARNINGS + 1)); }
fail() { printf '  %s✗%s %s\n' "$RED" "$RESET" "$1"; ERRORS=$((ERRORS + 1)); }
note() { printf '    %s\n' "$1"; }
fix()  { FIXES+=("$1"); }
section() { printf '\n%s=== %s ===%s\n' "$HEADING" "$1" "$RESET"; }
have() { command -v "$1" >/dev/null 2>&1; }
# sysctl -n, also when /usr/sbin is not on PATH (macOS).
sysctl_n() { { command -v sysctl >/dev/null && sysctl -n "$1" || /usr/sbin/sysctl -n "$1"; } 2>/dev/null; }
# First dotted version number in a string: "Packer v1.16.2" -> 1.16.2
version_of() { printf '%s\n' "$1" | grep -Eo '[0-9]+(\.[0-9]+)+' | head -1; }
# True when dotted version $1 is at least $2 (no sort -V: macOS bash/BSD).
at_least() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, x, "."); m = split(b, y, ".")
    for (i = 1; i <= (n > m ? n : m); i++) {
      if (x[i] + 0 > y[i] + 0) exit 0
      if (x[i] + 0 < y[i] + 0) exit 1
    }
    exit 0 }'
}

# --- VirtualBox and KVM ------------------------------------------------------

# 7.1 is the first with Apple Silicon support and createvm
# --platform-architecture; a distro's requirements.sh may ask for more.
VIRTUALBOX_MIN=${VIRTUALBOX_MIN:-7.1}
# The series install-deps installs from Oracle's apt repository.
VBOX_SERIES=7.2
# Where install-deps turns off kvm.enable_virt_at_load (see
# deps_kvm_for_virtualbox in install-deps-lib.sh).
KVM_VBOX_CONF=/etc/modprobe.d/kvm-virtualbox.conf

virtualbox_version() { version_of "$(VBoxManage --version 2>/dev/null)"; }
# Is enable_virt_at_load turned off in /etc/modprobe.d (by us or anyone)?
kvm_virt_at_load_off_conf() {
  grep -Eqs '^[[:space:]]*options[[:space:]]+kvm[[:space:]].*enable_virt_at_load=(0|n|N)\b' \
    /etc/modprobe.d/*.conf
}
# The loaded vendor module, kvm_intel or kvm_amd (empty if neither).
kvm_vendor_module() {
  local m
  for m in kvm_intel kvm_amd; do [ -d "/sys/module/$m" ] && { echo "$m"; return; }; done
}

# --- platform ---------------------------------------------------------------

# Sets HOST_OS (macos|linux|windows|other), HOST_ARCH (arm64|amd64|<uname -m>),
# PKG (brew|apt|pacman|dnf|zypper|msys2|cygwin|unknown), IS_WSL (0|1), ROSETTA (0|1) and
# PLATFORM (a readable label).
detect_platform() {
  local s m os_release id like
  s=${DOCTOR_UNAME_S:-$(uname -s)}
  m=${DOCTOR_UNAME_M:-$(uname -m)}
  IS_WSL=0 ROSETTA=0 PKG=unknown
  case $m in
    arm64|aarch64) HOST_ARCH=arm64 ;;
    x86_64|amd64)  HOST_ARCH=amd64 ;;
    *)             HOST_ARCH=$m ;;
  esac
  case $s in
    Darwin)
      HOST_OS=macos PKG=brew
      # An x86_64 shell on Apple Silicon runs under Rosetta and reports x86_64.
      if [ -z "${DOCTOR_UNAME_M:-}" ] && [ "$(sysctl_n sysctl.proc_translated)" = 1 ]; then
        ROSETTA=1 HOST_ARCH=arm64
      fi
      if [ "$HOST_ARCH" = arm64 ]; then PLATFORM="macOS, Apple Silicon (arm64)"
      else PLATFORM="macOS, Intel (amd64)"; fi
      ;;
    Linux)
      HOST_OS=linux
      os_release=${DOCTOR_OS_RELEASE:-/etc/os-release}
      id=$( (. "$os_release" 2>/dev/null; echo "${ID:-}") )
      like=$( (. "$os_release" 2>/dev/null; echo "${ID_LIKE:-}") )
      case " $id $like " in
        *" debian "*|*" ubuntu "*)          PKG=apt ;;
        *" arch "*)                         PKG=pacman ;;
        *" fedora "*|*" rhel "*|*" centos "*) PKG=dnf ;;
        *" suse "*|*" opensuse "*)          PKG=zypper ;;
      esac
      PLATFORM="Linux, $( (. "$os_release" 2>/dev/null; echo "${PRETTY_NAME:-$id}") ) ($HOST_ARCH)"
      if [ -z "${DOCTOR_UNAME_S:-}" ] && grep -qi microsoft /proc/version 2>/dev/null; then
        IS_WSL=1 PLATFORM="$PLATFORM under WSL2"
      fi
      ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT)
      HOST_OS=windows PLATFORM="Windows ($s, $HOST_ARCH)"
      # Git Bash also says MINGW64, but has no pacman.
      case $s in
        CYGWIN*) PKG=cygwin ;;
        MSYS*)   PKG=msys2 ;;
        MINGW*)  if have pacman; then PKG=msys2; fi ;;
      esac ;;
    *)
      HOST_OS=other PLATFORM="$s ($HOST_ARCH)" ;;
  esac
}

# As in the Makefile: on Windows, the box to build is the WSL2 one, where the
# distro has it. Call it after detect_platform.
WSL2_BY_DEFAULT=0
default_providers() {
  if [ "$HOST_OS" = windows ] && [ "${WSL2:-none}" != none ] && [ -z "$(echo ${PROVIDERS:-})" ]; then
    PROVIDERS=wsl2 WSL2_BY_DEFAULT=1
  fi
}

# Can the WSL distro that make build uses run the build? --exec runs it
# without a shell; -u root is how the build runs.
wsl_build_distro_ok() {
  # shellcheck disable=SC2086  # one optional argument pair
  [ "$(MSYS2_ARG_CONV_EXCL='*' wsl.exe ${WSL_BUILD_DISTRO:+-d $WSL_BUILD_DISTRO} -u root --exec \
      bash -c 'type unshare chroot tar xz gzip >/dev/null && echo ok' </dev/null 2>/dev/null | tr -d '\r\0')" = ok ]
}

# What Windows says about itself, as KEY=VALUE lines: the state of the optional
# features (1 is on; one that this edition doesn't have is not listed), if a
# hypervisor runs, if this is Windows Server, and if this user may manage
# Hyper-V. The feature names are the same on Windows 11 and Windows Server.
# Get-WindowsOptionalFeature would need an elevated shell; this doesn't.
windows_state() {
  if [ -n "${DOCTOR_WINDOWS:-}" ]; then printf '%s\n' "$DOCTOR_WINDOWS"; return; fi
  # shellcheck disable=SC2016  # PowerShell's variables
  powershell.exe -NoProfile -NonInteractive -Command '
    Get-CimInstance Win32_OptionalFeature |
      Where-Object { $_.Name -in "VirtualMachinePlatform", "Microsoft-Hyper-V", "Microsoft-Hyper-V-Management-PowerShell" } |
      ForEach-Object { "$($_.Name)=$($_.InstallState)" }
    "hypervisor=$((Get-CimInstance Win32_ComputerSystem).HypervisorPresent)"
    "server=$((Get-CimInstance Win32_OperatingSystem).ProductType -ne 1)"
    $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    "hyperv_user=$($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
      $me.IsInRole([Security.Principal.SecurityIdentifier]"S-1-5-32-578"))"
  ' </dev/null 2>/dev/null | tr -d '\r'
}

# Does the distro build on Linux on amd64, and so in WSL2?
builds_in_wsl2() { case " $SUPPORTED " in *" linux/amd64 "*) ;; *) return 1 ;; esac; }

# Does this edition of Windows have Hyper-V, on or off? Yes if Windows won't say.
windows_has_hyperv() {
  local state
  state=$(windows_state)
  case $state in *hypervisor=*) ;; *) return 0 ;; esac
  printf '%s\n' "$state" | grep '^Microsoft-Hyper-V=' >/dev/null
}

# check_windows_features wsl2|hyperv: is what that box needs turned on? For
# hyperv it sets HYPERV_STATE: none (this edition of Windows doesn't have it),
# off, denied (on, but not usable from this shell), on or unknown.
HYPERV_STATE=unknown
check_windows_features() {
  local state restart="then restart Windows"
  section "Windows features"
  state=$(windows_state)
  has() { printf '%s\n' "$state" | grep -xF "$1" >/dev/null; }
  if ! printf '%s\n' "$state" | grep '^hypervisor=' >/dev/null; then
    warn "could not ask Windows which features are on"
    return
  fi
  if [ "$1" = wsl2 ]; then
    if has VirtualMachinePlatform=1; then ok "Virtual Machine Platform is on (WSL2 needs it)"
    else
      fail "Virtual Machine Platform is off (WSL2 needs it)"
      fix "wsl --install --no-distribution   # in an elevated PowerShell, $restart"
    fi
  elif has Microsoft-Hyper-V=1; then
    HYPERV_STATE=on
    ok "Hyper-V is on"
    if has Microsoft-Hyper-V-Management-PowerShell=1; then ok "Hyper-V's PowerShell module (Vagrant needs it)"
    else
      HYPERV_STATE=denied
      fail "Hyper-V's PowerShell module is off (Vagrant needs it)"
      fix "Enable-WindowsOptionalFeature -Online -All -FeatureName Microsoft-Hyper-V-Management-PowerShell   # in an elevated PowerShell"
    fi
    if has hyperv_user=True; then ok "this shell may manage Hyper-V"
    else
      HYPERV_STATE=denied
      fail "this shell may not manage Hyper-V"
      fix "use an elevated shell, or join the Hyper-V Administrators group and sign in again"
    fi
  elif printf '%s\n' "$state" | grep '^Microsoft-Hyper-V=' >/dev/null; then
    HYPERV_STATE=off
    fail "Hyper-V is off"
    if has server=True; then fix "Install-WindowsFeature Hyper-V -IncludeManagementTools   # in an elevated PowerShell, $restart"
    else fix "Enable-WindowsOptionalFeature -Online -All -FeatureName Microsoft-Hyper-V   # in an elevated PowerShell, $restart"; fi
  else
    HYPERV_STATE=none
    fail "this edition of Windows doesn't have Hyper-V (Home doesn't; Pro, Enterprise, Education and Server do)"
    if builds_in_wsl2; then fix "to build the Hyper-V box here: make build PROVIDERS=hyperv in WSL2 on Windows 11, with nested virtualization (/dev/kvm); scripts/doctor there says what it needs"
    else fix "to build the Hyper-V box: on macOS on amd64 (an Intel Mac)"; fi
    fix "to test it: Windows Pro or Server, on this machine or another"
    return
  fi
  if has hypervisor=True; then ok "the Windows hypervisor is running"
  else
    fail "the Windows hypervisor is not running"
    fix "restart Windows if a feature was just turned on; else turn on VT-x/AMD-V in the firmware settings, or run: bcdedit /set hypervisorlaunchtype auto   # elevated, $restart"
  fi
}

# Is a program installed in Windows, also when this shell leaves out the Windows
# PATH (as MSYS2 does)? where.exe would search only the PATH it gets from here.
in_windows_path() {
  powershell.exe -NoProfile -NonInteractive -Command "
    \$env:Path = ('Machine', 'User' | ForEach-Object { [Environment]::GetEnvironmentVariable('Path', \$_) }) -join ';'
    exit [int](-not (Get-Command '$1' -CommandType Application -ErrorAction SilentlyContinue))
  " </dev/null >/dev/null 2>&1
}

# The package that has a command, in MSYS2 and Cygwin.
windows_package() {
  case $PKG:$1 in
    *:shasum) echo perl ;;
    *:ssh) echo openssh ;;
    msys2:qemu-img) echo mingw-w64-ucrt-x86_64-qemu-image-util ;;
    *) echo "$1" ;;
  esac
}

# Tools the distro's mise.toml installs (mise install).
MISE_TOOLS="packer jq gh"

# The install command for one requirement on this platform.
install_hint() {
  # The tools in mise.toml are Windows programs there; make needs the shell's.
  case "$PKG:$1" in
    msys2:packer|msys2:vagrant|cygwin:packer|cygwin:vagrant) echo "choco install $1   # in an elevated PowerShell"; return ;;
    cygwin:qemu-img|cygwin:xorriso)
      # Cygwin has no qemu-img, and MSYS2's xorriso works from it.
      echo "install MSYS2 and $1 in it (pacman -S $(PKG=msys2; windows_package "$1")), then add its ucrt64/bin and usr/bin to the end of Cygwin's PATH"; return ;;
    msys2:gh|cygwin:gh) echo "choco install gh   # in an elevated PowerShell; or winget install GitHub.cli"; return ;;
    msys2:*)  echo "pacman -S --needed $(windows_package "$1")"; return ;;
    cygwin:*)
      if have apt-cyg; then echo "apt-cyg install $(windows_package "$1")"
      else echo "choco install -y --source=cygwin $(windows_package "$1")   # in an elevated PowerShell"; fi
      return ;;
  esac
  case " $MISE_TOOLS " in
    *" $1 "*) if have mise && [ -f mise.toml ]; then echo "mise install"; return; fi ;;
  esac
  # Commands whose package has another name.
  case "$PKG:$1" in
    apt:xz)     set -- xz-utils ;;
    dnf:shasum) set -- perl-Digest-SHA ;;
    *:shasum)   set -- perl ;;
    *:unshare)  set -- util-linux ;;
    *:chroot)   set -- coreutils ;;
  esac
  local q_sys q_apt q_dnf fw_apt fw_pac fw_dnf
  if [ "$HOST_ARCH" = arm64 ]; then
    q_sys=qemu-system-aarch64 q_apt=qemu-system-arm q_dnf=qemu-system-aarch64
    fw_apt=qemu-efi-aarch64 fw_pac=edk2-aarch64 fw_dnf=edk2-aarch64
  else
    q_sys=qemu-base q_apt=qemu-system-x86 q_dnf=qemu-system-x86
    fw_apt=ovmf fw_pac=edk2-ovmf fw_dnf=edk2-ovmf
  fi
  case "$PKG:$1" in
    brew:packer)     echo "brew install hashicorp/tap/packer" ;;
    brew:qemu|brew:qemu-img|brew:firmware) echo "brew install qemu" ;;
    brew:vagrant)    echo "brew install --cask hashicorp/tap/hashicorp-vagrant" ;;
    brew:virtualbox)
      if have VBoxManage; then echo "brew upgrade --cask virtualbox   # $VIRTUALBOX_MIN or later"
      else echo "brew install --cask virtualbox   # $VIRTUALBOX_MIN or later"; fi ;;
    brew:gh)         echo "brew install gh" ;;
    brew:*)          echo "brew install $1" ;;

    apt:packer|apt:vagrant)
      echo "sudo apt-get install $1   # from HashiCorp's apt repository: https://developer.hashicorp.com/$1/install" ;;
    apt:qemu)        echo "sudo apt-get install $q_apt" ;;
    apt:qemu-img)    echo "sudo apt-get install qemu-utils" ;;
    apt:firmware)    echo "sudo apt-get install $fw_apt" ;;
    apt:iso)         echo "sudo apt-get install xorriso" ;;
    apt:libvirt)     echo "sudo apt-get install libvirt-daemon-system libvirt-clients" ;;
    apt:libvirt-dev) echo "sudo apt-get install libvirt-dev ruby-dev build-essential" ;;
    apt:virtualbox)
      if [ "$HOST_ARCH" = amd64 ]; then
        if have mise && [ -f mise.toml ]; then echo "mise run deps --virtualbox   # VirtualBox $VBOX_SERIES from Oracle's apt repository"
        else echo "scripts/install-deps --virtualbox   # VirtualBox $VBOX_SERIES from Oracle's apt repository"; fi
      else
        echo "install VirtualBox $VIRTUALBOX_MIN+ from https://www.virtualbox.org/wiki/Linux_Downloads"
      fi ;;
    *:virtualbox)    echo "install VirtualBox $VIRTUALBOX_MIN+ from https://www.virtualbox.org/wiki/Linux_Downloads" ;;
    apt:*)           echo "sudo apt-get install $1" ;;

    pacman:vagrant)  echo "install vagrant from the AUR (it is not in Arch's repositories) or https://developer.hashicorp.com/vagrant/install" ;;
    pacman:qemu)     echo "sudo pacman -S $q_sys" ;;
    pacman:qemu-img) echo "sudo pacman -S qemu-img" ;;
    pacman:firmware) echo "sudo pacman -S $fw_pac" ;;
    pacman:iso)      echo "sudo pacman -S libisoburn" ;;
    pacman:libvirt)  echo "sudo pacman -S libvirt && sudo systemctl enable --now libvirtd" ;;
    pacman:libvirt-dev) echo "sudo pacman -S --needed base-devel libvirt" ;;
    pacman:gh)       echo "sudo pacman -S github-cli" ;;
    pacman:*)        echo "sudo pacman -S $1" ;;

    dnf:packer|dnf:vagrant)
      echo "sudo dnf install $1   # from HashiCorp's repository: https://developer.hashicorp.com/$1/install" ;;
    dnf:qemu)        echo "sudo dnf install $q_dnf" ;;
    dnf:qemu-img)    echo "sudo dnf install qemu-img" ;;
    dnf:firmware)    echo "sudo dnf install $fw_dnf" ;;
    dnf:iso)         echo "sudo dnf install xorriso" ;;
    dnf:libvirt)     echo "sudo dnf install libvirt && sudo systemctl enable --now libvirtd" ;;
    dnf:libvirt-dev) echo "sudo dnf install libvirt-devel ruby-devel gcc make" ;;
    dnf:*)           echo "sudo dnf install $1" ;;

    zypper:qemu)     echo "sudo zypper install qemu" ;;
    zypper:iso)      echo "sudo zypper install xorriso" ;;
    zypper:*)        echo "sudo zypper install $1   # or see its download page" ;;

    *:iso)           echo "install xorriso with your package manager" ;;
    *:firmware)      echo "install your distro's UEFI firmware for $HOST_ARCH (OVMF/AAVMF, edk2)" ;;
    *:libvirt-dev)   echo "install libvirt's development files, Ruby headers and a C compiler (vagrant-libvirt builds against them)" ;;
    *)               echo "install $1 with your package manager" ;;
  esac
}

check_platform() {
  local hyperv_builds=no
  section "Platform"
  ok "$PLATFORM"
  case $HOST_OS in
    windows)
      if [ "${HYPERV:-none}" = none ]; then :
      elif ! windows_has_hyperv; then hyperv_builds=never
      else hyperv_builds=${HYPERV_ON_WINDOWS:-no}; fi
      if [ "${WSL2:-none}" != none ]; then
        fail "on Windows, only the WSL2 box of $BOX (PROVIDERS=wsl2, the default here)$( [ $hyperv_builds = yes ] && echo " and the Hyper-V box (PROVIDERS=hyperv)" ) can be built"
      else
        fail "$BOX can't be built on Windows: its builds use HVF on macOS or KVM on Linux"
      fi
      if builds_in_wsl2; then fix "for the other boxes: build on macOS or Linux, or in WSL2 on Windows 11 with nested virtualization (/dev/kvm)"
      else fix "build it on a supported host: $SUPPORTED"; fi
      if [ $hyperv_builds = never ]; then
        note "this edition of Windows doesn't have Hyper-V, so the Hyper-V box can't be tested here$(builds_in_wsl2 && echo ", only built in WSL2")"
      elif [ "${HYPERV:-none}" != none ]; then
        note "the Hyper-V box can be $( [ $hyperv_builds = yes ] && echo "built and " )tested here if Hyper-V is on: PROVIDERS=hyperv mise run doctor"
      fi
      return 1 ;;
    other)
      fail "$PLATFORM is not a supported build host (macOS or Linux only)"
      return 1 ;;
  esac
  if [ "$ROSETTA" = 1 ]; then
    fail "this shell runs under Rosetta (x86_64) on Apple Silicon; boxes are built natively, never emulated"
    fix "arch -arm64 /bin/bash -l   # then run make from that native shell"
  fi
  if [ "$IS_WSL" = 1 ]; then
    note "WSL2 counts as a Linux host if it has /dev/kvm (nested virtualization, Windows 11)."
  fi
  if [ "$HOST_OS" = linux ] && [ "$PKG" = unknown ]; then
    warn "unrecognised Linux distribution: install hints below are generic"
  fi
  local p="$HOST_OS/$HOST_ARCH"
  case " $SUPPORTED " in
    *" $p "*) ok "$BOX builds on $p" ;;
    *)
      fail "$BOX does not build on $p (supported: $SUPPORTED)"
      case "$DISTRO:$p" in
        archlinux:*/arm64) note "Arch Linux publishes no arm64 cloud image; build on an Intel Mac or an x86 Linux host." ;;
        ubuntu:linux/*)    note "Linux hosts are on the roadmap for the Ubuntu box; build on a Mac for now." ;;
      esac
      return 1 ;;
  esac
}

check_virtualization() {
  section "Hardware virtualization"
  if [ "$HOST_OS" = macos ]; then
    if [ "$(sysctl_n kern.hv_support)" = 1 ]; then
      ok "Hypervisor.framework (HVF) available"
    else
      fail "Hypervisor.framework is not available (kern.hv_support is not 1)"
      fix "run on a Mac with virtualization support, not inside a VM without nested virtualization"
    fi
    return
  fi
  if [ ! -e /dev/kvm ]; then
    fail "/dev/kvm does not exist"
    if [ "$IS_WSL" = 1 ]; then
      fix "enable nested virtualization for WSL2: nestedVirtualization=true under [wsl2] in %UserProfile%\\.wslconfig, then wsl --shutdown"
    elif [ "$HOST_ARCH" = arm64 ]; then
      fix "use an arm64 host whose kernel has KVM (bare metal, or a VM with nested virtualization), then: sudo modprobe kvm"
    else
      fix "enable VT-x/AMD-V in the firmware settings, then: sudo modprobe kvm_intel   # or kvm_amd"
    fi
  elif [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    ok "/dev/kvm is usable"
  else
    fail "no read/write access to /dev/kvm"
    fix "sudo usermod -aG kvm \$USER   # then log out and back in"
  fi
}

check_build_tools() {
  section "Build tools"
  local v q fw_code fw_vars share

  # mise installs packer, jq and gh from mise.toml, and the rest with
  # mise run deps; the build itself doesn't need it.
  if have mise; then
    ok "mise $(version_of "$(mise --version 2>/dev/null)")"
  else
    warn "mise not found (optional: it installs packer, jq and gh, and runs mise run deps)"
    fix "$( [ "$HOST_OS" = macos ] && echo "brew install mise" || echo "curl https://mise.run | sh   # or see https://mise.jdx.dev/installing-mise.html")"
  fi

  if have packer; then
    v=$(version_of "$(packer --version 2>/dev/null)")
    if at_least "$v" 1.9; then ok "packer $v"
    else fail "packer $v (need 1.9 or later)"; fix "$(install_hint packer)"; fi
    # The plugins this distro's templates require (packer/plugins.pkr.hcl).
    local installed wanted missing="" p
    installed=$(packer plugins installed 2>/dev/null)
    wanted=$(sed -n 's|.*source *= *"github.com/hashicorp/\([a-z0-9-]*\)".*|\1|p' packer/plugins.pkr.hcl 2>/dev/null)
    for p in $wanted; do
      printf '%s\n' "$installed" | grep -q "/packer-plugin-${p}_" || missing="$missing $p"
    done
    if [ -z "$missing" ]; then
      ok "packer plugins: $(echo $wanted)"
    else
      warn "packer plugins not installed yet:$missing (make build installs them)"
      fix "make init"
    fi
  else
    fail "packer not found"; fix "$(install_hint packer)"
  fi

  if [ "$HOST_ARCH" = arm64 ]; then q=qemu-system-aarch64; else q=qemu-system-x86_64; fi
  if have "$q"; then
    ok "$q $(version_of "$("$q" --version 2>/dev/null | head -1)")"
  else
    fail "$q not found"; fix "$(install_hint qemu)"
  fi
  have qemu-img && ok "qemu-img" || { fail "qemu-img not found"; fix "$(install_hint qemu-img)"; }

  # UEFI firmware, where the Makefiles look for it.
  if [ "$HOST_OS" = macos ]; then
    share=$(brew --prefix 2>/dev/null || echo /opt/homebrew)/share/qemu
    if [ "$HOST_ARCH" = arm64 ]; then fw_code=$share/edk2-aarch64-code.fd fw_vars=$share/edk2-arm-vars.fd
    else fw_code=$share/edk2-x86_64-code.fd fw_vars=$share/edk2-i386-vars.fd; fi
  else
    local pairs p
    if [ "$HOST_ARCH" = arm64 ]; then
      pairs="/usr/share/AAVMF/AAVMF_CODE.fd:/usr/share/AAVMF/AAVMF_VARS.fd
/usr/share/edk2/aarch64/QEMU_CODE.fd:/usr/share/edk2/aarch64/QEMU_VARS.fd
/usr/share/edk2/aarch64/QEMU_EFI-pflash.raw:/usr/share/edk2/aarch64/vars-template-pflash.raw"
    else
      pairs="/usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd
/usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd
/usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd"
    fi
    fw_code=${EFI_CODE:-} fw_vars=${EFI_VARS:-}
    if [ -z "$fw_code" ]; then
      for p in $pairs; do
        if [ -f "${p%%:*}" ] && [ -f "${p#*:}" ]; then fw_code=${p%%:*} fw_vars=${p#*:}; break; fi
      done
    fi
  fi
  if [ -n "$fw_code" ] && [ -f "$fw_code" ] && [ -f "$fw_vars" ]; then
    ok "UEFI firmware: $fw_code"
  else
    fail "no UEFI firmware for $HOST_ARCH${fw_code:+ (looked for $fw_code)}"
    fix "$(install_hint firmware)"
  fi

  # Packer writes the build's cloud-init seed CD with one of these.
  if have xorriso || have mkisofs || have hdiutil; then
    ok "ISO tool: $(basename "$(command -v xorriso || command -v mkisofs || command -v hdiutil)")"
  else
    fail "no ISO tool (xorriso, mkisofs or hdiutil) for the cloud-init seed CD"
    fix "$(install_hint iso)"
  fi

  for v in jq ${EXTRA_TOOLS:-}; do
    have "$v" && ok "$v" || { fail "$v not found"; fix "$(install_hint "$v")"; }
  done
  have make && ok "make" || {
    fail "make not found"
    if [ "$HOST_OS" = macos ]; then fix "xcode-select --install"; else fix "$(install_hint make)"; fi
  }
}

# vagrant plugin list, read once by check_vagrant and used again by check_vz.
VAGRANT_PLUGINS=""

check_vagrant() {
  section "Vagrant (make test)"
  local v key
  if ! have vagrant; then
    fail "vagrant not found"; fix "$(install_hint vagrant)"
  else
    v=$(version_of "$(vagrant --version 2>/dev/null)")
    if at_least "$v" 2.4; then ok "vagrant $v"
    else fail "vagrant $v (need 2.4 or later, which reads the catalog's architecture)"; fix "$(install_hint vagrant)"; fi
    VAGRANT_PLUGINS=$(vagrant plugin list 2>/dev/null)
  fi

  # Packer logs into the build VM with Vagrant's insecure key; Vagrant copies
  # its keys into ~/.vagrant.d the first time it loads.
  key=${VAGRANT_HOME:-$HOME/.vagrant.d}/insecure_private_keys/vagrant.key.ed25519
  if [ -f "$key" ]; then
    ok "Vagrant insecure key (the build logs in with it)"
  else
    fail "missing $key (the build logs in with it)"
    fix "vagrant box list   # any vagrant command copies Vagrant's insecure keys into ~/.vagrant.d"
  fi

  if [ "$HOST_OS" = macos ]; then
    if printf '%s\n' "$VAGRANT_PLUGINS" | grep -q '^vagrant-qemu '; then
      ok "vagrant-qemu plugin $(version_of "$(printf '%s\n' "$VAGRANT_PLUGINS" | grep '^vagrant-qemu ')")"
    else
      fail "vagrant-qemu plugin not installed (make test boots the libvirt box with it)"
      fix "vagrant plugin install vagrant-qemu"
    fi
  else
    local uri=${LIBVIRT_DEFAULT_URI:-qemu:///system}
    if ! have virsh; then
      fail "virsh not found (libvirt)"; fix "$(install_hint libvirt)"
    elif virsh -c "$uri" uri >/dev/null 2>&1; then
      ok "libvirt reachable ($uri)"
      if virsh -c "$uri" pool-info default >/dev/null 2>&1; then
        ok "libvirt storage pool \"default\""
      else
        warn "no libvirt storage pool named \"default\" (vagrant-libvirt uses it)"
        fix "virsh -c $uri pool-define-as default dir --target /var/lib/libvirt/images && virsh -c $uri pool-autostart default && virsh -c $uri pool-start default"
      fi
    else
      fail "cannot connect to libvirt ($uri)"
      fix "sudo systemctl enable --now libvirtd && sudo usermod -aG libvirt \$USER   # then log out and back in"
    fi
    if printf '%s\n' "$VAGRANT_PLUGINS" | grep -q '^vagrant-libvirt '; then
      ok "vagrant-libvirt plugin $(version_of "$(printf '%s\n' "$VAGRANT_PLUGINS" | grep '^vagrant-libvirt ')")"
    else
      fail "vagrant-libvirt plugin not installed (make test boots the libvirt box with it)"
      fix "$(install_hint libvirt-dev)"
      fix "vagrant plugin install vagrant-libvirt"
    fi
  fi
}

check_virtualbox() {
  local need=$VIRTUALBOX v
  case " ${PROVIDERS:-} " in
    *" virtualbox "*) [ "$need" = none ] || need=required ;;
    "  ")             ;;
    *)                need=none ;;
  esac
  [ "$need" = none ] && return
  section "VirtualBox"
  if have VBoxManage; then
    v=$(virtualbox_version)
    if at_least "$v" "$VIRTUALBOX_MIN"; then ok "VirtualBox $v"
    else
      fail "VirtualBox $v (need $VIRTUALBOX_MIN or later${VIRTUALBOX_MIN_WHY:+: $VIRTUALBOX_MIN_WHY})"
      fix "$(install_hint virtualbox)"
    fi
    [ "$HOST_OS" = linux ] && check_kvm_for_virtualbox
  elif [ "$need" = required ]; then
    fail "VBoxManage not found (the default build includes the virtualbox box)"
    fix "$(install_hint virtualbox)"
    fix "or build without it: make build PROVIDERS=libvirt"
  else
    warn "VBoxManage not found: only the libvirt box will be built"
    fix "$(install_hint virtualbox)   # optional, for the virtualbox box"
  fi
}

# The vz box (VARIANT=docker) boots with vagrant-vz, which runs each VM as a
# vfkit process on Apple's Virtualization framework: macOS only.
check_vz() {
  local need=${VZ:-none} report=warn
  [ "$need" = none ] && return
  [ "$HOST_OS" = macos ] || return
  [ "${VARIANT:-}" = docker ] && report=fail
  section "vz (make ... VARIANT=docker)"
  if have vfkit; then
    ok "vfkit $(version_of "$(vfkit --version 2>/dev/null)")"
  else
    $report "vfkit not found (vagrant-vz runs each VM with it)"; fix "$(install_hint vfkit)"
  fi
  if printf '%s\n' "$VAGRANT_PLUGINS" | grep -q '^vagrant-vz '; then
    ok "vagrant-vz plugin $(version_of "$(printf '%s\n' "$VAGRANT_PLUGINS" | grep '^vagrant-vz ')")"
  else
    $report "vagrant-vz plugin not installed (make test VARIANT=docker boots the vz box with it)"
    fix "vagrant plugin install vagrant-vz"
  fi
  note "not checked: make test VARIANT=docker needs a terminal with macOS Local"
  note "Network access, or it fails with \"No route to host\""
}

# The hyperv box is built with the same tools as the libvirt box, so there is
# nothing more to install; it is only checked when PROVIDERS asks for it.
check_hyperv() {
  case " ${PROVIDERS:-} " in *" hyperv "*) ;; *) return ;; esac
  section "Hyper-V"
  if [ "${HYPERV:-none}" = none ]; then
    fail "$BOX has no Hyper-V box"
  elif [ "$HOST_ARCH" != amd64 ]; then
    fail "the hyperv box is amd64 only, and boxes are never emulated"
    fix "build it on an amd64 host"
  else
    ok "builds here with the libvirt box's tools"
    note "make test PROVIDERS=hyperv needs a Windows host with Hyper-V"
  fi
}

# The wsl2 box needs no VM, Packer or QEMU, so PROVIDERS=wsl2 on its own runs
# this instead of all the checks for the VM boxes. It is the one box that
# also builds on native Windows. The arguments are the commands to look for
# that no other check has covered. Only checked when PROVIDERS asks for it.
check_wsl2() {
  local c
  case " ${PROVIDERS:-} " in *" wsl2 "*) ;; *) return ;; esac
  section "WSL2"
  [ "${WSL2:-none}" != none ] || { fail "$BOX has no WSL2 box"; return; }
  ok "$PLATFORM"
  case $HOST_OS in
    windows)
      if [ "$WSL2_BY_DEFAULT" = 1 ]; then
        note "checking for the WSL2 box, the one that is built on Windows"
      fi
      if wsl_build_distro_ok; then
        ok "WSL distro to build in: ${WSL_BUILD_DISTRO:-the default one}"
      else
        fail "${WSL_BUILD_DISTRO:-the default WSL distro} can't run the build (bash, unshare, chroot, tar, xz and gzip)"
        fix "wsl --install -d Ubuntu, then WSL_BUILD_DISTRO=Ubuntu make build PROVIDERS=wsl2"
      fi
      # make test runs this one, not the ssh of Windows.
      if [ -x /usr/bin/ssh ]; then ok "ssh"; else fail "/usr/bin/ssh not found (make test uses it)"; fix "$(install_hint ssh)"; fi ;;
    linux)
      for c in unshare chroot xz gzip sudo; do
        if have "$c"; then ok "$c"; else fail "$c not found"; fix "$(install_hint "$c")"; fi
      done
      note "make test PROVIDERS=wsl2 needs Windows with WSL2" ;;
    *) fail "a WSL2 box is built on Linux or Windows"; return ;;
  esac
  for c in "$@"; do
    if have "$c"; then ok "$c"; else fail "$c not found"; fix "$(install_hint "$c")"; fi
  done
}

# On Linux, KVM must not hold VT-x while it is idle, or VirtualBox VMs
# cannot start (see deps_kvm_for_virtualbox in install-deps-lib.sh).
check_kvm_for_virtualbox() {
  local live mod
  live=$(cat /sys/module/kvm/parameters/enable_virt_at_load 2>/dev/null)
  mod=$(kvm_vendor_module); mod=${mod:-kvm_intel}
  case $live in
    N) ok "KVM takes VT-x only while a KVM VM runs, so VirtualBox can run between them" ;;
    Y)
      fail "KVM holds VT-x while its module is loaded (kvm.enable_virt_at_load=Y), so VirtualBox VMs cannot start"
      kvm_virt_at_load_off_conf || fix "echo 'options kvm enable_virt_at_load=0' | sudo tee $KVM_VBOX_CONF"
      fix "sudo modprobe -r $mod kvm && sudo modprobe $mod   # with no QEMU/libvirt VM running; or reboot" ;;
    *) ;;  # kvm not loaded, or a kernel before 6.12: KVM takes VT-x per VM
  esac
}

# PROVIDERS=hyperv on Windows, the only place to test a Hyper-V box. It is
# made from the libvirt image on macOS or Linux, or for a distro with
# HYPERV_ON_WINDOWS=yes on Hyper-V itself.
check_hyperv_windows() {
  local c tools="make jq vagrant" key
  section "Hyper-V"
  ok "$PLATFORM"
  if [ "${HYPERV:-none}" = none ]; then fail "$BOX has no Hyper-V box"; return; fi
  if [ "$HOST_ARCH" != amd64 ]; then fail "the hyperv box is amd64 only, and boxes are never emulated"; return; fi
  # First, because without Hyper-V nothing below is of use. (The build in WSL2
  # is the Linux one, which doctor checks when it runs there.)
  check_windows_features hyperv
  [ "$HYPERV_STATE" != none ] || return
  section "Tools"
  if [ "${HYPERV_ON_WINDOWS:-no}" = yes ]; then
    tools="$HYPERV_BUILD_TOOLS vagrant"
  else
    warn "the Hyper-V box can't be built on Windows yet, only tested"
    note "build it on macOS or Linux (amd64), copy it into boxes/, then make test PROVIDERS=hyperv"
  fi
  for c in $tools; do
    if have "$c"; then ok "$c"
    elif [ "$c" = xorriso ] && have mkisofs; then ok "mkisofs"
    else
      fail "$c not found"
      if [ "$c" = qemu-img ] && [ -x /ucrt64/bin/qemu-img ]; then
        fix "use MSYS2's UCRT64 shell, or add /ucrt64/bin to the PATH: qemu-img is there"
      elif [ "$PKG" = msys2 ] && [ "$c" = packer -o "$c" = vagrant ] && in_windows_path "$c"; then
        fix "set MSYS2_PATH_TYPE=inherit in Windows and open a new shell: $c is installed, but MSYS2 leaves out the Windows PATH"
      else
        fix "$(install_hint "$c")"
      fi
    fi
  done
  if [ "${HYPERV_ON_WINDOWS:-no}" = yes ]; then
    # Vagrant and Packer are Windows programs: their home is not the shell's.
    key=$(cygpath -u "${VAGRANT_HOME:-$USERPROFILE/.vagrant.d}")/insecure_private_keys/vagrant.key.ed25519
    if [ -f "$key" ]; then ok "Vagrant insecure key (the build logs in with it)"
    else
      fail "missing $key (the build logs in with it)"
      fix "vagrant box list   # any vagrant command copies Vagrant's insecure keys into .vagrant.d"
    fi
  fi
  # Hyper-V can't list its switches when it is off or this shell may not use it.
  case ${HYPERV_ON_WINDOWS:-no}:$HYPERV_STATE in yes:on|yes:unknown) check_hyperv_network ;; esac
}

# What make build PROVIDERS=hyperv uses on Windows (preflight in the Makefile).
HYPERV_BUILD_TOOLS="make packer qemu-img xorriso jq curl shasum"

# The switch and address the build would use now.
check_hyperv_network() {
  local out
  section "Hyper-V network (make build)"
  if out=$(powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
      -File ../scripts/hyperv-network.ps1 2>&1 </dev/null); then
    ok "build VM's switch and address: $(printf '%s\n' "$out" | tr -d '\r' | sed -n 's/.*"\(switch_name\|address\)": *"\(.*\)".*/\2/p' | paste -sd, - | sed 's/,/, /')"
    note "make test needs DHCP on its switch; HYPERV_SWITCH names one for both"
  else
    fail "$(printf '%s\n' "$out" | tr -d '\r' | head -1)"
    fix "set HYPERV_SWITCH, and HYPERV_ADDRESS for an external switch (see \"Hyper-V\" in README.md)"
  fi
}

check_publish() {
  section "Publishing (make publish)"
  if ! have gh; then
    warn "gh not found (only needed to publish)"; fix "$(install_hint gh)"
  elif gh auth status >/dev/null 2>&1; then
    ok "gh $(version_of "$(gh --version 2>/dev/null | head -1)"), signed in"
  else
    warn "gh is not signed in (only needed to publish)"; fix "gh auth login"
  fi
}

check_disk() {
  section "Disk space"
  # A build holds the cloud image, the output image and the compressed box.
  local avail_kb need_gb=15
  avail_kb=$(df -Pk . 2>/dev/null | awk 'NR == 2 { print $4 }')
  if [ -z "$avail_kb" ]; then
    warn "could not read free disk space"
  elif [ "$avail_kb" -ge $((need_gb * 1024 * 1024)) ]; then
    ok "$((avail_kb / 1024 / 1024)) GB free"
  else
    warn "only $((avail_kb / 1024 / 1024)) GB free (a build needs about $need_gb GB)"
    fix "free some space, or remove old builds: make clean"
  fi
}

# Does the distro have a box for every name in PROVIDERS? make checks this too.
check_providers() {
  local p boxes=libvirt bad=0
  [ "${VIRTUALBOX:-none}" = none ] || boxes="$boxes virtualbox"
  [ "${HYPERV:-none}" = none ] || boxes="$boxes hyperv"
  [ "${WSL2:-none}" = none ] || boxes="$boxes wsl2"
  for p in ${PROVIDERS:-}; do
    case " $boxes " in *" $p "*) continue ;; esac
    if [ "$p" = vz ] && [ "${VZ:-none}" != none ]; then
      [ "$HOST_OS" != macos ] || continue
      [ $bad = 1 ] || section "Providers"
      fail "the vz box (VARIANT=docker) is built and tested on macOS only"
    else
      [ $bad = 1 ] || section "Providers"
      fail "$BOX has no $p box"
      fix "name one or more of these in PROVIDERS: $boxes"
    fi
    bad=1
  done
  return $bad
}

doctor_summary() {
  if [ ${#FIXES[@]} -gt 0 ]; then
    printf '%s=== %s ===%s\n' "$HEADING" "To fix" "$RESET"
    printf '  %s\n' "${FIXES[@]}" | awk '!seen[$0]++'
    echo ""
  fi
  echo "$ERRORS error(s), $WARNINGS warning(s)"
  [ "$ERRORS" -eq 0 ]
}

doctor_main() {
  printf 'Checking this machine for building and testing %s (%s/)\n' "$BOX" "$DISTRO"
  detect_platform
  default_providers
  if ! check_providers; then echo ""; doctor_summary; return; fi
  if [ "$(echo ${PROVIDERS:-})" = wsl2 ]; then
    check_wsl2 make jq curl shasum
    [ "$HOST_OS" != windows ] || check_windows_features wsl2
    check_publish
    check_disk
  elif [ "$HOST_OS" = windows ] && [ "$(echo ${PROVIDERS:-})" = hyperv ]; then
    check_hyperv_windows
    [ "$HYPERV_STATE" = none ] || check_disk
  elif check_platform; then
    check_virtualization
    check_build_tools
    check_vagrant
    check_virtualbox
    check_vz
    check_hyperv
    check_wsl2 shasum
    check_publish
    check_disk
  else
    check_wsl2 make jq curl shasum
  fi
  echo ""
  # mise run deps installs everything the platform hints below name.
  # On Windows it does so for the boxes that are built there.
  if [ "$ERRORS" -gt 0 ] && [ "$HYPERV_STATE" != none ] && have mise && [ -f mise.toml ] && [ -x scripts/install-deps ] &&
    { [ "$HOST_OS" != windows ] || [ "$(echo ${PROVIDERS:-})" = wsl2 ] ||
      { [ "$(echo ${PROVIDERS:-})" = hyperv ] && [ "${HYPERV_ON_WINDOWS:-no}" = yes ]; }; }; then
    FIXES=("mise run deps   # installs what is missing below, for this platform" ${FIXES[@]+"${FIXES[@]}"})
  fi
  doctor_summary
}
