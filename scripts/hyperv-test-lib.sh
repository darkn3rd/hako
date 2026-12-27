# shellcheck shell=bash
# Helpers for testing the Hyper-V boxes, shared by each distro's
# scripts/test-box.sh and scripts/fixtures. Source it. The boxes are built on
# a Mac or Linux, but Hyper-V runs only on Windows, where these scripts run
# in an MSYS2 or Git Bash shell and vagrant is a native Windows program. On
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

# hyperv_vagrant_config: provider settings for a test Vagrantfile. With
# several virtual switches Vagrant stops and asks which one to use, so name
# one in HYPERV_SWITCH ("Default Switch" on Windows 10 and 11).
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
