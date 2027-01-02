#!/usr/bin/env bash
# Print the URL and sha256 checksum ("URL sha256:HEX") of the latest Gentoo
# stage3 (systemd) tarball for an architecture. The WSL2 box starts from it.
#
#   scripts/stage3.sh ARCH(arm64|amd64)
#
# As for the disk images (see cloud-image.sh), the file name carries its
# build timestamp, so it is read from latest-stage3-<arch>-systemd.txt.
set -euo pipefail
export LC_ALL=C

arch=$1
case $arch in arm64|amd64) ;; *) echo "unsupported arch $arch" >&2; exit 2 ;; esac

base=https://distfiles.gentoo.org/releases/$arch/autobuilds
latest=$(curl -fsSL "$base/latest-stage3-$arch-systemd.txt")
# Payload line: "<timestamp>/stage3-<arch>-systemd-<timestamp>.tar.xz <size>"
path=$(printf '%s\n' "$latest" | awk -v a="$arch" '$1 ~ "/stage3-" a "-systemd-[0-9TZ]*\\.tar\\.xz$" { print $1; exit }')
[[ -n $path ]] || { echo "no stage3 listed in $base/latest-stage3-$arch-systemd.txt" >&2; exit 1; }

url=$base/$path
file=${path##*/}
sum=$(curl -fsSL "$url.sha256" | awk -v f="$file" '$2 == f && $1 ~ /^[0-9a-f]{64}$/ { print $1; exit }')
[[ -n $sum ]] || { echo "no sha256 for $file in $url.sha256" >&2; exit 1; }

echo "$url sha256:$sum"
