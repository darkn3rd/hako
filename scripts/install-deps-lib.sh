# Shared installer for each distro's scripts/install-deps: installs what
# building and testing that distro's boxes needs on this platform, skipping
# what is already there. packer, jq and gh are not here: they come from the
# distro's mise.toml (mise install, which mise run deps runs first).
#
# A distro's scripts/install-deps sources its requirements.sh (DISTRO, BOX,
# SUPPORTED, VIRTUALBOX, EXTRA_TOOLS: see doctor-lib.sh), then this file, and
# calls install_deps_main "$@". PROVIDERS from the environment narrows it as
# for the doctor: PROVIDERS=libvirt skips VirtualBox.
#
#   --dry-run, -n   print the commands instead of running them
#   --virtualbox    also install VirtualBox where it is optional (Linux)
#
# Supported: macOS with Homebrew; Debian/Ubuntu (apt), Arch (pacman) and
# Fedora (dnf), with sudo; MSYS2 (pacman) and Cygwin (apt-cyg or Chocolatey) on
# Windows, for the WSL2 box, and with PROVIDERS=hyperv for the Hyper-V box
# where it is built there. Other platforms get the doctor's advice instead.
# VirtualBox on Linux: Debian/Ubuntu on amd64 only, from Oracle's repository.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/doctor-lib.sh"

DRY_RUN=0 NOTES=() NO_VAGRANT=0 WITH_VBOX=0
# The distro's scripts/install-deps, for --help (it cds before calling main).
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
# Print a command, then run it (unless --dry-run). Arguments are one command;
# run_sh takes a shell string for pipelines and redirections.
run()    { printf '  %s$%s %s\n' "$HEADING" "$RESET" "$*"; [ "$DRY_RUN" = 1 ] || "$@"; }
run_sh() { printf '  %s$%s %s\n' "$HEADING" "$RESET" "$1"; [ "$DRY_RUN" = 1 ] || bash -c "$1"; }
later()  { NOTES+=("$1"); }
# Words without repeats, in order: package lists plus EXTRA_TOOLS.
uniq_words() { printf '%s\n' "$@" | awk 'NF && !seen[$0]++' | tr '\n' ' '; }

# Does this distro build a VirtualBox box here? required, optional or none,
# as in the doctor: PROVIDERS overrides, and --virtualbox makes optional
# required (installs it).
virtualbox_need() {
  local need=$VIRTUALBOX
  case " ${PROVIDERS:-} " in
    *" virtualbox "*) [ "$need" = none ] || need=required ;;
    "  ")             ;;
    *)                need=none ;;
  esac
  [ "$WITH_VBOX" = 1 ] && [ "$need" = optional ] && need=required
  echo "$need"
}

virtualbox_ok() {
  have VBoxManage && at_least "$(virtualbox_version)" "$VIRTUALBOX_MIN"
}

deps_macos() {
  local formulae="" vb
  section "Homebrew packages"
  if ! have brew; then
    fail "Homebrew not found"
    NO_VAGRANT=1
    later "install Homebrew (https://brew.sh), then run this again"
    return 1
  fi
  if [ "$HOST_ARCH" = arm64 ]; then have qemu-system-aarch64 || formulae="$formulae qemu"
  else have qemu-system-x86_64 || formulae="$formulae qemu"; fi
  case $formulae in *qemu*) ;; *) have qemu-img || formulae="$formulae qemu" ;; esac
  for t in ${EXTRA_TOOLS:-}; do have "$t" || formulae="$formulae $t"; done
  if [ -n "$formulae" ]; then run brew install $formulae; else ok "QEMU$( [ -n "${EXTRA_TOOLS:-}" ] && echo " and ${EXTRA_TOOLS}") already installed"; fi

  if have vagrant; then ok "vagrant already installed"
  else run brew install --cask hashicorp/tap/hashicorp-vagrant; fi

  vb=$(virtualbox_need)
  if [ "$vb" = none ]; then :
  elif virtualbox_ok; then ok "VirtualBox $(virtualbox_version) already installed"
  elif [ "$vb" = required ] && have VBoxManage; then
    run brew upgrade --cask virtualbox
  elif [ "$vb" = required ]; then
    run brew install --cask virtualbox
    later "VirtualBox: allow its system extension if macOS asks (System Settings > Privacy & Security)"
  else
    later "optional: brew install --cask virtualbox   # adds the virtualbox box to make build"
  fi
}

deps_linux() {
  local pkgs q fw
  section "System packages ($PKG)"
  if ! have sudo && [ "$(id -u)" != 0 ]; then
    fail "sudo not found"; later "install sudo, or run this as root"; return 1
  fi
  local SUDO=sudo; [ "$(id -u)" = 0 ] && SUDO=
  case $PKG in
    apt)
      if [ "$HOST_ARCH" = arm64 ]; then q=qemu-system-arm fw=qemu-efi-aarch64; else q=qemu-system-x86 fw=ovmf; fi
      pkgs="$q qemu-utils $fw xorriso libvirt-daemon-system libvirt-clients libvirt-dev ruby-dev build-essential curl gnupg"
      run $SUDO apt-get update
      run $SUDO apt-get install -y $(uniq_words $pkgs ${EXTRA_TOOLS:-})
      if have vagrant; then ok "vagrant already installed"
      else
        # Vagrant comes from HashiCorp's apt repository (distro packages are old).
        run_sh "curl -fsSL https://apt.releases.hashicorp.com/gpg | $SUDO gpg --dearmor --yes -o /usr/share/keyrings/hashicorp-archive-keyring.gpg"
        run_sh "echo \"deb [arch=\$(dpkg --print-architecture) signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com \$(. /etc/os-release; echo \"\${UBUNTU_CODENAME:-\$VERSION_CODENAME}\") main\" | $SUDO tee /etc/apt/sources.list.d/hashicorp.list >/dev/null"
        run $SUDO apt-get update
        run $SUDO apt-get install -y vagrant
      fi
      ;;
    pacman)
      if [ "$HOST_ARCH" = arm64 ]; then q=qemu-system-aarch64 fw=edk2-aarch64; else q=qemu-base fw=edk2-ovmf; fi
      pkgs="$q qemu-img $fw libisoburn libvirt dnsmasq base-devel curl"
      run $SUDO pacman -S --needed --noconfirm $(uniq_words $pkgs ${EXTRA_TOOLS:-})
      if have vagrant; then ok "vagrant already installed"
      elif have paru; then run paru -S --needed --noconfirm vagrant
      elif have yay; then run yay -S --needed --noconfirm vagrant
      else
        fail "vagrant is not in Arch's repositories, and no AUR helper (paru, yay) was found"
        NO_VAGRANT=1
        later "install vagrant from the AUR or https://developer.hashicorp.com/vagrant/install, then run this again for its plugin"
      fi
      ;;
    dnf)
      if [ "$HOST_ARCH" = arm64 ]; then q=qemu-system-aarch64 fw=edk2-aarch64; else q=qemu-system-x86 fw=edk2-ovmf; fi
      pkgs="$q qemu-img $fw xorriso libvirt libvirt-devel ruby-devel gcc make curl"
      run $SUDO dnf install -y $(uniq_words $pkgs ${EXTRA_TOOLS:-})
      if have vagrant; then ok "vagrant already installed"
      else
        # Fedora's own vagrant is older than 2.4; use HashiCorp's repository.
        run $SUDO dnf install -y dnf-plugins-core
        if dnf config-manager addrepo --help >/dev/null 2>&1; then
          run $SUDO dnf config-manager addrepo --overwrite --from-repofile=https://rpm.releases.hashicorp.com/fedora/hashicorp.repo
        else
          run $SUDO dnf config-manager --add-repo https://rpm.releases.hashicorp.com/fedora/hashicorp.repo
        fi
        run $SUDO dnf install -y vagrant
      fi
      ;;
    *)
      fail "no installer for this Linux distribution"
      NO_VAGRANT=1
      later "install the packages the doctor lists: scripts/doctor"
      return 1 ;;
  esac

  section "libvirt and KVM access"
  run $SUDO systemctl enable --now libvirtd
  local groups="" g
  for g in kvm libvirt; do
    if id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$g"; then ok "$USER is in the $g group"
    else groups="${groups:+$groups,}$g"; fi
  done
  if [ -n "$groups" ]; then
    run $SUDO usermod -aG "$groups" "$USER"
    later "log out and back in (or reboot) so the new $groups group membership applies"
  fi

  deps_virtualbox_linux
}

# VirtualBox on Linux, where the distro builds that box. Debian/Ubuntu on
# amd64 get it from Oracle's apt repository (distro packages lag behind);
# elsewhere, the download page. It builds its kernel driver (vboxdrv) for
# the running kernel, so it needs that kernel's headers.
deps_virtualbox_linux() {
  local vb hdr
  vb=$(virtualbox_need)
  [ "$vb" = none ] && return
  section "VirtualBox"
  if virtualbox_ok; then
    ok "VirtualBox $(virtualbox_version) already installed"
  elif [ "$vb" = optional ]; then
    if have VBoxManage; then
      warn "VirtualBox $(virtualbox_version) is older than $VIRTUALBOX_MIN${VIRTUALBOX_MIN_WHY:+ ($VIRTUALBOX_MIN_WHY)}"
    fi
    later "optional, for the virtualbox box: mise run deps --virtualbox   # or scripts/install-deps --virtualbox"
    return
  elif [ "$PKG" = apt ] && [ "$HOST_ARCH" = amd64 ]; then
    run_sh "curl -fsSL https://www.virtualbox.org/download/oracle_vbox_2016.asc | $SUDO gpg --dearmor --yes -o /usr/share/keyrings/oracle-virtualbox-2016.gpg"
    run_sh "echo \"deb [arch=amd64 signed-by=/usr/share/keyrings/oracle-virtualbox-2016.gpg] https://download.virtualbox.org/virtualbox/debian \$(. /etc/os-release; echo \"\${UBUNTU_CODENAME:-\$VERSION_CODENAME}\") contrib\" | $SUDO tee /etc/apt/sources.list.d/virtualbox.list >/dev/null"
    run $SUDO apt-get update
    # Headers for the running kernel, when the distro has them (a custom
    # kernel may not; vboxdrv then has to be built by hand).
    hdr=linux-headers-$(uname -r)
    apt-cache show "$hdr" >/dev/null 2>&1 || hdr=
    run $SUDO apt-get install -y $hdr "virtualbox-$VBOX_SERIES"
    if [ "$DRY_RUN" = 0 ]; then
      if ! virtualbox_ok; then
        fail "VirtualBox $VIRTUALBOX_MIN or later is still not installed"
        later "install VirtualBox $VIRTUALBOX_MIN+ from https://www.virtualbox.org/wiki/Linux_Downloads"
      elif ! grep -q '^vboxdrv ' /proc/modules; then
        warn "VirtualBox's kernel driver (vboxdrv) is not loaded"
        later "build and load vboxdrv for this kernel: sudo /sbin/vboxconfig   # with Secure Boot on, it must be signed first"
      fi
    fi
  else
    fail "no VirtualBox installer here for $PLATFORM"
    later "install VirtualBox $VIRTUALBOX_MIN+ from https://www.virtualbox.org/wiki/Linux_Downloads, then run this again"
    return
  fi
  deps_kvm_for_virtualbox
}

# KVM and VirtualBox both need the CPU's VT-x/AMD-V, and only one can hold
# it at a time. Since Linux 6.12, KVM takes it as soon as its module loads
# (kvm.enable_virt_at_load=Y), so VirtualBox VMs fail to start with
# VERR_VMX_IN_VMX_ROOT_MODE even when no KVM VM runs. With it off, KVM takes
# VT-x only while a KVM VM runs, and the two take turns, as make build does
# (QEMU builds the image, then VirtualBox adds the Guest Additions).
deps_kvm_for_virtualbox() {
  local live mod
  if ! modinfo -p kvm 2>/dev/null | grep -q '^enable_virt_at_load:'; then
    ok "KVM takes VT-x only while a KVM VM runs (this kernel has no enable_virt_at_load)"
    return
  fi
  if kvm_virt_at_load_off_conf; then
    ok "KVM set to take VT-x only while a KVM VM runs (enable_virt_at_load=0)"
  else
    run_sh "echo 'options kvm enable_virt_at_load=0' | $SUDO tee $KVM_VBOX_CONF >/dev/null"
  fi
  # The setting applies when the kvm module loads again.
  live=$(cat /sys/module/kvm/parameters/enable_virt_at_load 2>/dev/null)
  [ "$live" = Y ] || return 0
  mod=$(kvm_vendor_module)
  if [ -n "$mod" ] && [ "$(cat "/sys/module/$mod/refcnt" 2>/dev/null)" = 0 ] \
    && run_sh "$SUDO modprobe -r $mod kvm && $SUDO modprobe $mod"; then
    [ "$DRY_RUN" = 1 ] || ok "KVM reloaded with enable_virt_at_load=0"
  else
    warn "KVM is in use (a KVM VM is running), so the setting applies after it stops"
    later "stop the running QEMU/libvirt VMs, then: sudo modprobe -r ${mod:-kvm_intel} kvm && sudo modprobe ${mod:-kvm_intel}   # or reboot"
  fi
}

# Windows builds the WSL2 box, which needs neither QEMU nor Vagrant: the
# shell's own make, jq, curl, shasum and ssh, and a WSL distro to build in.
# mise's jq doesn't count, because make doesn't find it outside mise.
deps_windows() {
  local t pkgs=""
  section "Packages ($PKG)"
  for t in make jq curl shasum ssh; do
    [ -x "/usr/bin/$t" ] || [ -x "/usr/bin/core_perl/$t" ] || pkgs="$pkgs $(windows_package "$t")"
  done
  if [ -z "$pkgs" ]; then ok "make, jq, curl, shasum and ssh already installed"
  else
    # shellcheck disable=SC2086  # a list of packages
    case $PKG in
      msys2) run pacman -S --needed --noconfirm $pkgs || fail "pacman could not install$pkgs" ;;
      cygwin)
        if have apt-cyg; then run apt-cyg install $pkgs || fail "apt-cyg could not install$pkgs"
        else
          fail "not installed:$pkgs"
          later "in an elevated PowerShell: choco install -y --source=cygwin$pkgs"
        fi ;;
      *)
        fail "not installed:$pkgs"
        later "use an MSYS2 or Cygwin shell, where this script can install them" ;;
    esac
    # Cygwin's setup skips a package it doesn't know without an error.
    if [ "$DRY_RUN" = 0 ] && [ "$ERRORS" = 0 ]; then
      for t in make jq curl shasum ssh; do have "$t" || fail "$t is still not installed"; done
    fi
  fi

  # Turning features on needs an elevated shell and a restart: only say so.
  check_windows_features wsl2
  NOTES+=(${FIXES[@]+"${FIXES[@]}"})

  section "WSL"
  if wsl_build_distro_ok; then ok "WSL distro to build in: ${WSL_BUILD_DISTRO:-the default one}"
  else
    warn "${WSL_BUILD_DISTRO:-the default WSL distro} can't run the build, or there is none"
    later "in PowerShell: wsl --install -d Ubuntu   # then WSL_BUILD_DISTRO=Ubuntu make build"
  fi
}

# The Hyper-V box: the shell's packages, and Packer and Vagrant for Windows
# through Chocolatey, which needs an elevated shell, so those are only named.
deps_windows_hyperv() {
  local c pkgs="" t=/usr/bin
  section "Packages ($PKG)"
  if [ "$PKG" = msys2 ]; then
    for c in make jq curl shasum xorriso; do
      [ -x "$t/$c" ] || [ -x "$t/core_perl/$c" ] || pkgs="$pkgs $(windows_package "$c")"
    done
    [ -x /ucrt64/bin/qemu-img ] || have qemu-img || pkgs="$pkgs $(windows_package qemu-img)"
    # shellcheck disable=SC2086  # a list of packages
    if [ -z "$pkgs" ]; then ok "make, jq, curl, shasum, xorriso and qemu-img already installed"
    else run pacman -S --needed --noconfirm $pkgs || fail "pacman could not install$pkgs"; fi
  else
    for c in make jq curl shasum xorriso qemu-img; do
      if have "$c"; then ok "$c already installed"
      else fail "$c not installed"; later "$(install_hint "$c")"; fi
    done
  fi
  section "Packer and Vagrant"
  for c in packer vagrant; do
    if have "$c" || where.exe "$c" >/dev/null 2>&1; then ok "$c already installed"
    else warn "$c not installed"; later "$(install_hint "$c")"; fi
  done
  check_windows_features hyperv
  NOTES+=(${FIXES[@]+"${FIXES[@]}"})
}

deps_vagrant() {
  local plugin
  section "Vagrant"
  if [ "$HOST_OS" = macos ]; then plugin=vagrant-qemu; else plugin=vagrant-libvirt; fi
  # (A dry run assumes the steps above installed it, unless one couldn't.)
  if ! have vagrant && { [ "$DRY_RUN" = 0 ] || [ "$NO_VAGRANT" = 1 ]; }; then
    warn "vagrant is not installed, so its plugin and keys are skipped"
    return
  fi
  if have vagrant && vagrant plugin list 2>/dev/null | grep -q "^$plugin "; then
    ok "$plugin plugin already installed"
  else
    run vagrant plugin install "$plugin"
  fi
  # Packer logs into the build VM with Vagrant's insecure key, which Vagrant
  # copies into ~/.vagrant.d the first time it loads.
  if [ -f "${VAGRANT_HOME:-$HOME/.vagrant.d}/insecure_private_keys/vagrant.key.ed25519" ]; then
    ok "Vagrant insecure key in place"
  else
    run_sh "vagrant box list >/dev/null"
  fi
}

install_deps_main() {
  while [ $# -gt 0 ]; do
    case $1 in
      -n|--dry-run) DRY_RUN=1 ;;
      --virtualbox) WITH_VBOX=1 ;;
      -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$SELF"; return 0 ;;
      *) echo "unknown option: $1" >&2; return 2 ;;
    esac
    shift
  done
  printf 'Installing what %s (%s/) needs on this machine%s\n' "$BOX" "$DISTRO" \
    "$( [ "$DRY_RUN" = 1 ] && echo ' (dry run: printing commands only)')"
  detect_platform
  default_providers
  if [ "$HOST_OS" = windows ] && [ "${WSL2:-none}" != none ] && [ "$(echo ${PROVIDERS:-})" = wsl2 ]; then
    deps_windows
    deps_summary
    return
  fi
  if [ "$HOST_OS" = windows ] && [ "${HYPERV_ON_WINDOWS:-no}" = yes ] && [ "$(echo ${PROVIDERS:-})" = hyperv ]; then
    deps_windows_hyperv
    deps_summary
    return
  fi
  if ! check_platform || [ "$ERRORS" -gt 0 ]; then
    echo ""; [ ${#FIXES[@]} -eq 0 ] || printf '  %s\n' "${FIXES[@]}"
    return 1
  fi
  have mise || later "packer, jq and gh come from mise.toml: install mise (https://mise.jdx.dev), then mise install"

  case $HOST_OS in
    macos) deps_macos ;;
    linux) deps_linux ;;
  esac
  deps_vagrant
  deps_summary
}

deps_summary() {
  echo ""
  if [ ${#NOTES[@]} -gt 0 ]; then
    printf '%s=== %s ===%s\n' "$HEADING" "Still to do" "$RESET"
    printf '  %s\n' "${NOTES[@]}"
    echo ""
  fi
  if [ "$ERRORS" -gt 0 ]; then
    echo "$ERRORS step(s) could not be done; see above."
    return 1
  fi
  echo "Done. Check the result with: mise run doctor"
}
