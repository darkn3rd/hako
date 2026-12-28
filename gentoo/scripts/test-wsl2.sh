#!/usr/bin/env bash
# Import a WSL2 box as a throwaway WSL distro and check it, then remove it.
# Runs on Windows, in an MSYS2 or Git Bash shell. It calls wsl.exe itself:
# the vagrant-wsl2 provider that will use the box is still being written.
#
#   scripts/test-wsl2.sh BOX_FILE VERSION ARCH
#
# DOCKER_TEST=0 skips installing Docker, MAX_BOOT is the boot limit in seconds.
set -euo pipefail

box_file=$1 version=$2 arch=$3
max_boot=${MAX_BOOT:-15}

case $(uname -s) in
  MSYS*|MINGW*|CYGWIN*) ;;
  *) echo "FAIL: the wsl2 box can only be tested on Windows" >&2; exit 1 ;;
esac
# Paths in the guest must reach wsl.exe as they are.
export MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1 WSL_UTF8=1

fail() { echo "FAIL: $*" >&2; exit 1; }
clean() { tr -d '\r\0'; }

check_config=$(cd "$(dirname "$0")/../../third_party/moby" && pwd)/check-config.sh
name=hako-test-gentoo-$$
workdir=$(mktemp -d "${TMPDIR:-/tmp}/hako-test.XXXXXX")
imported=

# guest USER SCRIPT: run a script in the distro. Through stdin, because
# wsl.exe mangles quotes in long arguments. A failing command is named.
# The braces make bash read the whole script before it runs any of it, so that
# a program in it can't swallow the rest.
guest() {
  printf '%s\n' "trap 'echo \"FAIL: in the guest: \$BASH_COMMAND\" >&2' ERR" '{' "$2" '} </dev/null' | wsl.exe -d "$name" -u "$1" --cd / --exec bash -euo pipefail -s | clean
}

# check_state WHEN: wait for systemd to finish starting, and fail on failed
# units. WSL2 distros share one cgroup tree, so while another one with systemd
# runs, user@UID.service can't start here. That happens to every distro, Ubuntu
# included, so it is let through, but only with that reason in the journal.
# (Looking for running distros instead misses one that has just stopped.)
check_state() {
  local state failed unit
  state=$(guest root 'timeout 60 systemctl is-system-running --wait || true')
  if [[ $state == degraded ]]; then
    failed=$(guest root 'systemctl --failed --plain --no-legend --no-pager')
    for unit in $(awk '{ print $1 }' <<<"$failed"); do
      [[ $unit == user@*.service ]] &&
        guest root "journalctl -b -u $unit --no-pager | grep -q 'spawn executor: Device or resource busy'" ||
        { echo "$failed" >&2; fail "$1: $unit failed"; }
    done
    [[ -n $failed ]] || fail "$1: degraded, but no failed unit"
    echo "$1: ok, but no systemd user session (another WSL distro was running)"
    return
  fi
  [[ $state == running ]] || { guest root 'systemctl list-jobs --no-pager' >&2; fail "$1: system state is $state"; }
  echo "$1: ok, system state: running"
}

cleanup() {
  # Every WSL2 distro shares one network namespace, so what the Docker test
  # put there would outlive this one.
  # Retried: wsl.exe can fail to find a distro while another one is removed.
  local try
  for try in 1 2 3; do
    [[ -n $imported ]] || break
    guest root '
      systemctl stop docker.service docker.socket 2>/dev/null || true
      if [ -f /root/rules4 ]; then
        ip link delete docker0 2>/dev/null || true
        iptables-restore < /root/rules4; ip6tables-restore < /root/rules6
        sysctl -q -p /root/sysctl
      fi' && break
    [[ $try != 3 ]] || echo "WARNING: Docker's bridge and rules may be left in the WSL network; wsl --shutdown clears them" >&2
    sleep 2
  done
  [[ -z $imported ]] || wsl.exe --unregister "$name" | clean || true
  rm -rf "$workdir"
}
trap cleanup EXIT

[[ -f $box_file ]] || fail "no $box_file (make build PROVIDERS=wsl2)"
tar -C "$workdir" -xf "$box_file"
jq -e --arg a "$arch" '.provider == "wsl2" and .architecture == $a' < "$workdir/metadata.json" >/dev/null ||
  fail "metadata.json is not for provider wsl2, $arch"

imported=1
wsl.exe --import "$name" "$(cygpath -w "$workdir/distro")" "$(cygpath -w "$workdir/box.wsl")" --version 2 | clean

start=$SECONDS
check_state "first start"
echo "first start took $((SECONDS - start))s"
guest root 'systemd-analyze time'
seconds=$(guest root 'systemctl show -p UserspaceTimestampMonotonic -p FinishTimestampMonotonic --value | sort -n | xargs' |
  LC_ALL=C awk '{ printf "%.1f", ($2 - $1) / 1000000 }')
echo "boot time: ${seconds}s (limit ${max_boot}s)"
LC_ALL=C awk -v s="$seconds" -v m="$max_boot" 'BEGIN { exit !(s > 0 && s <= m) }' || fail "boot took ${seconds}s"

# The default user, as wsl -d NAME gives it (no -u).
[[ $(wsl.exe -d "$name" --cd / --exec id -un | clean) == vagrant ]] || fail "the default user is not vagrant"

guest vagrant "version=$version"'
  test "$(id -u)" = 1000
  sudo -n true; echo "passwordless sudo: ok"
  grep -qx "VERSION=$version" /etc/hako-release; cat /etc/hako-release
  test -s /etc/machine-id
  test ! -e /etc/portage/gnupg; echo "no shared Portage signing key: ok"
  test "$(findmnt -no OPTIONS /mnt/c | grep -c "uid=1000")" = 1
  # The handler is shared by all running distros, so another one can hide that
  # this one did not register it.
  systemctl is-active systemd-binfmt.service
  # Retried: this failed once while other distros were being created.
  for try in $(seq 1 10); do
    out=$(/mnt/c/Windows/System32/cmd.exe /c ver 2>&1) && break || sleep 1
  done
  grep -q "Microsoft Windows" <<<"$out" || {
    # The cause of that is not known: show if the handler is still registered.
    { echo "FAIL: cmd.exe: $out"
      grep -H "" /proc/sys/fs/binfmt_misc/status /proc/sys/fs/binfmt_misc/WSLInterop* || true
      sudo -n journalctl -b -u systemd-binfmt.service --no-pager || true; } >&2
    exit 1
  }
  echo "Windows drives and programs: ok"
  getent hosts gentoo.org; echo "DNS: ok"
  locale 2>&1 | { ! grep -i "cannot set"; }
  if [ -d /mnt/wslg ]; then ls -d /tmp/.X11-unix/X0; fi
  ls /etc/ssh/ssh_host_*_key.pub
  if systemctl is-active sshd.service sshd.socket; then exit 1; fi; echo "sshd: configured, not started"'

# A provider (or a user) can start sshd on a port of its own. The keys are
# Vagrant's public insecure ones.
port=$((20000 + $$ % 10000))
guest root "printf 'Port $port\n' > /etc/ssh/sshd_config.d/20-test.conf; systemctl start sshd.service"
key=$HOME/.vagrant.d/insecure_private_keys/vagrant.key.ed25519
if [[ ! -f $key ]]; then key=$(cygpath "$USERPROFILE")/.vagrant.d/insecure_private_keys/vagrant.key.ed25519; fi
if [[ -f $key ]]; then
  cp "$key" "$workdir/key"; chmod 600 "$workdir/key"
  /usr/bin/ssh -p "$port" -i "$workdir/key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    vagrant@127.0.0.1 'sudo -n true && echo "SSH from Windows: ok"'
else
  echo "SSH from Windows: skipped, no $key"
fi

# A second start must work too, and keep the identity made on the first.
identity='cat /etc/machine-id /etc/ssh/ssh_host_ed25519_key.pub | sha256sum'
before=$(guest root "$identity")
wsl.exe --terminate "$name" | clean
check_state restart
[[ $(guest root "$identity") == "$before" ]] || fail "machine-id or SSH host key changed on restart"
echo "machine-id and SSH host keys kept: ok"

# Docker, as for the VM boxes. The kernel is WSL's, not the box's.
wsl.exe -d "$name" -u root --cd / --exec env NO_COLOR=1 sh -s < "$check_config" | clean
if [[ ${DOCKER_TEST:-1} == 1 ]]; then
  if [[ $(guest root 'if ip link show docker0 >/dev/null 2>&1; then echo yes; fi') == yes ]]; then
    echo "Docker: skipped, another WSL distro is running it on the shared network"
  else
    guest root '
      exec 2>&1
      emerge-webrsync -q >/dev/null
      emerge --quiet --noreplace app-containers/docker app-containers/docker-cli
        iptables-save > /root/rules4; ip6tables-save > /root/rules6
        sysctl net.ipv4.ip_forward net.ipv6.conf.all.forwarding net.ipv6.conf.default.forwarding > /root/sysctl
      systemctl start docker
      docker info --format "storage driver: {{.Driver}}, cgroup: {{.CgroupVersion}}"
      docker run --rm busybox wget -q --spider http://example.com; echo "container egress: ok"
      docker run -d --name web -p '"$((port + 1))"':80 busybox \
        sh -c "mkdir -p /www && echo hako > /www/index.html && exec httpd -f -p 80 -h /www"
      for _ in $(seq 1 15); do
        if [ "$(curl -fsS http://127.0.0.1:'"$((port + 1))"'/ 2>/dev/null)" = hako ]; then ok=1; break; fi
        sleep 1
      done
      docker rm -f web
      [ -n "${ok:-}" ] || { echo "FAIL: no reply on the published port"; exit 1; }
      echo "published port: ok"'
  fi
fi

echo "PASS: hako/gentoo $version (wsl2)"
