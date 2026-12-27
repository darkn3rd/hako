#!/usr/bin/env bash
# Turn a distribution's root filesystem tarball into a WSL2 image: unpack it,
# run the distro's setup script in a chroot, and pack it as a .wsl file (a
# gzipped tar of the root filesystem).
#
#   HAKO_VERSION=... HAKO_IMAGE=... \
#     scripts/wsl2-rootfs.sh TARBALL SETUP_SCRIPT OUT.wsl FILE...
#
# The FILEs are copied to /tmp/hako in the chroot. Paths are relative to the
# current directory, because on Windows (MSYS2 or Git Bash) the script runs
# itself again inside a WSL distro: the default one, or WSL_BUILD_DISTRO. On
# Linux it runs itself again with sudo. Nothing is installed in that distro.
# The tree lives in a temporary directory under /var/tmp there.
set -euo pipefail

if [ "$#" -lt 3 ]; then
  echo "usage: $0 TARBALL SETUP_SCRIPT OUT.wsl [FILE...]" >&2
  exit 2
fi

vars=("HAKO_VERSION=${HAKO_VERSION:?}" "HAKO_IMAGE=${HAKO_IMAGE:?}")
case $(uname -s) in
  MSYS*|MINGW*|CYGWIN*)
    export MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1 WSL_UTF8=1
    # --exec: without it wsl.exe passes the arguments through a shell.
    exec wsl.exe ${WSL_BUILD_DISTRO:+-d "$WSL_BUILD_DISTRO"} -u root \
      --cd "$(cygpath -w "$PWD")" --exec env "${vars[@]}" bash "$0" "$@" ;;
  Linux) ;;
  *) echo "a WSL2 image is built on Linux, or on Windows in a WSL distro" >&2; exit 1 ;;
esac
[ "$(id -u)" = 0 ] || exec sudo env "${vars[@]}" bash "$0" "$@"

tarball=$1 setup=$2 out=$3
shift 3

work=$(mktemp -d /var/tmp/hako-wsl2.XXXXXX)
# The mounts below are in a mount namespace that is gone by now, so this
# never reaches the host's /dev; --one-file-system is a second guard.
trap 'rm -rf --one-file-system "$work"; rm -f "$out.part"' EXIT
root=$work/root
mkdir "$root"

tar -C "$root" -xpf "$tarball" --numeric-owner --xattrs-include='*.*'
mkdir -p "$root/tmp/hako"
[ "$#" = 0 ] || cp "$@" "$root/tmp/hako/"
# Not through stdin, which programs in the script could read from. bash keeps
# the file open, so the script may empty /tmp.
cp "$setup" "$root/tmp/hako-setup.sh"
# WSL and systemd-resolved hosts have a link here.
rm -f "$root/etc/resolv.conf"
cat /etc/resolv.conf > "$root/etc/resolv.conf"

# shellcheck disable=SC2016  # expands in the inner shell
unshare --mount --pid --fork --kill-child bash -euo pipefail -c '
  root=$1; shift
  mount -t proc proc "$root/proc"
  mount --rbind /sys "$root/sys"
  mount --rbind /dev "$root/dev"
  exec chroot "$root" /usr/bin/env -i HOME=/root TERM=dumb LANG=C.UTF-8 "$@" \
    /bin/bash --login /tmp/hako-setup.sh </dev/null
' _ "$root" "${vars[@]}"

# Only these attributes: a host with SELinux would add its labels.
tar -C "$root" --numeric-owner --xattrs --xattrs-include='security.capability' \
  --xattrs-include='user.*' -cf - . | gzip > "$out.part"
mv "$out.part" "$out"
if [ -n "${SUDO_UID:-}" ]; then chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$out"; fi
echo "Built WSL2 image: $out"
