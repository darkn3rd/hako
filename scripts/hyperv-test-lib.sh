# shellcheck shell=bash
# Helpers for testing the Hyper-V boxes, shared by each distro's
# scripts/test-box.sh and scripts/fixtures. Source it. Most boxes are built
# on a Mac or Linux, but Hyper-V runs only on Windows, where these scripts run
# in an MSYS2 or Cygwin shell and vagrant is a native Windows program. On
# other hosts everything here leaves paths and settings as they are.

on_windows() {
  case $(uname -s) in MSYS*|MINGW*|CYGWIN*) return 0 ;; *) return 1 ;; esac
}

# MSYS2 rewrites arguments that look like Unix paths when it starts a native
# program, which would turn a path in the guest (vagrant upload x /tmp/x)
# into one on the host. Turn that off; host_path converts the host's own.
if on_windows; then
  export MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1
fi

# host_path PATH: PATH as a native program on this host takes it.
host_path() {
  if on_windows; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}

# file_url PATH: file:///home/... or file:///C:/...
file_url() {
  if on_windows; then printf 'file:///%s\n' "$(cygpath -m "$1")"; else printf 'file://%s\n' "$1"; fi
}

# hyperv_allow DIR: let Hyper-V keep a VM in DIR, which Vagrant does under the
# Vagrantfile's directory. Hyper-V runs as SYSTEM (S-1-5-18), which has no
# access to directories made in Cygwin's /tmp.
hyperv_allow() {
  case $(uname -s) in CYGWIN*) ;; *) return 0 ;; esac
  icacls.exe "$(cygpath -w "$1")" /grant '*S-1-5-18:(OI)(CI)F' >/dev/null
}

# hyperv_pick_switch: set HYPERV_SWITCH to the switch that the build on Windows
# would use, or fail and say why. With several virtual switches Vagrant stops
# and asks which one to use, which a test can't answer.
hyperv_lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
hyperv_pick_switch() {
  local name
  name=$(powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
    -File "$(host_path "$hyperv_lib_dir/hyperv-network.ps1")" -SwitchOnly </dev/null) || return 1
  export HYPERV_SWITCH=${name%$'\r'}
}

# hyperv_vagrant_config: provider settings for a test Vagrantfile, with the
# switch in HYPERV_SWITCH if it is set.
hyperv_vagrant_config() {
  cat <<'EOF'
  config.vm.provider "hyperv" do |hv|
    hv.memory = 2048
    hv.cpus   = 2
  end
EOF
  if [[ -n ${HYPERV_SWITCH:-} ]]; then
    printf '  config.vm.network "public_network", bridge: "%s"\n' "$HYPERV_SWITCH"
  fi
}

# Runs in the guest: a Generation 2 VM on Hyper-V, with the KVP daemon
# running (Vagrant can also find the VM without it, but slower and only on
# some switches).
# shellcheck disable=SC2034  # used by the scripts that source this file
hyperv_guest_check='set -e
  test "$(systemd-detect-virt)" = microsoft
  test -d /sys/firmware/efi
  echo "Hyper-V Generation 2: ok"
  systemctl is-active hv-kvp-daemon.service hypervkvpd.service | grep -qx active
  echo "Hyper-V KVP daemon: ok"'

# hyperv_wait_for_ssh [SECONDS]: after vagrant reload, wait until SSH answers.
# Vagrant tries the VM's last address while the VM still boots. When looking
# that address up fails, Windows sends its traffic through the default route
# for a while, so the next connection can time out though the VM is up.
hyperv_wait_for_ssh() {
  local limit=${1:-180} start=$SECONDS
  until vagrant ssh -c true </dev/null >/dev/null 2>&1; do
    if (( SECONDS - start >= limit )); then
      echo "FAIL: no SSH $(( SECONDS - start ))s after vagrant reload" >&2
      return 1
    fi
    sleep 2
  done
  echo "SSH after reload: ok ($(( SECONDS - start ))s)"
}

# The hyperv-smb fixture: /vagrant as an SMB share of the fixture's directory.
# Vagrant needs a Windows account for it. Without one it asks, which a test
# can't answer, so name one in HAKO_SMB_USERNAME and HAKO_SMB_PASSWORD.

# hyperv_smb_skip_reason: print why the SMB fixture can't run here and return
# 0, or return 1 when it can.
hyperv_smb_skip_reason() {
  [[ -n ${HAKO_SMB_USERNAME:-} && -n ${HAKO_SMB_PASSWORD:-} ]] ||
    { echo "set HAKO_SMB_USERNAME and HAKO_SMB_PASSWORD (a Windows account)"; return 0; }
  # 544 is Administrators; it is listed only when the shell is elevated.
  [[ " $(id -G) " == *" 544 "* ]] ||
    { echo "sharing a folder needs an elevated shell"; return 0; }
  return 1
}

# hyperv_smb_vagrant_config: the shared folder, for a test Vagrantfile. It
# names the variables, so the password is never written to the file.
hyperv_smb_vagrant_config() {
  cat <<'EOF'
  # The account is read from the environment; without it Vagrant asks.
  config.vm.synced_folder ".", "/vagrant", type: "smb",
    smb_username: ENV["HAKO_SMB_USERNAME"],
    smb_password: ENV["HAKO_SMB_PASSWORD"]
EOF
}

# hyperv_smb_shares: how many Windows shares the current directory has.
hyperv_smb_shares() {
  # shellcheck disable=SC2016  # expands in PowerShell
  HAKO_SHARE_DIR=$(cygpath -w "$PWD") powershell.exe -NoProfile -NonInteractive -Command \
    '$ErrorActionPreference = "Stop"; @(Get-SmbShare | Where-Object Path -eq $env:HAKO_SHARE_DIR).Count' \
    </dev/null | tr -d '\r\n'
}

# hyperv_smb_check: with the VM up, check that /vagrant is an SMB mount of the
# current directory and that each side reads what the other just wrote.
hyperv_smb_check() {
  local token=$$-$RANDOM-$RANDOM shares back
  shares=$(hyperv_smb_shares) || return 1
  [[ $shares == 1 ]] ||
    { echo "FAIL: expected one Windows share of $PWD, found '$shares'" >&2; return 1; }
  rm -f smb-from-guest.txt || return 1
  printf '%s\n' "$token" > smb-from-windows.txt || return 1
  # shellcheck disable=SC2016  # expands in the guest
  vagrant ssh -c "token=$token; "'
    fs=$(findmnt -n -o FSTYPE -M /vagrant)
    [ "$fs" = cifs ] || { echo "FAIL: /vagrant is not an SMB mount (${fs:-not mounted})" >&2; exit 1; }
    [ "$(cat /vagrant/smb-from-windows.txt)" = "$token" ] ||
      { echo "FAIL: the guest does not see the file from Windows" >&2; exit 1; }
    echo "guest-$token" > /vagrant/smb-from-guest.txt ||
      { echo "FAIL: the guest cannot write to /vagrant" >&2; exit 1; }' || return 1
  back=$(tr -d '\r\n' < smb-from-guest.txt) || return 1
  [[ $back == "guest-$token" ]] ||
    { echo "FAIL: Windows does not see the file from the guest" >&2; return 1; }
  echo "SMB shared folder: ok"
}

# hyperv_smb_check_removed: destroy the VM and check that its share is gone.
hyperv_smb_check_removed() {
  local shares
  vagrant destroy -f || return 1
  shares=$(hyperv_smb_shares) || return 1
  [[ $shares == 0 ]] ||
    { echo "FAIL: vagrant destroy left a Windows share of $PWD" >&2; return 1; }
  echo "SMB share removed: ok"
}
