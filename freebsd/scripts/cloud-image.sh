#!/usr/bin/env bash
# Print the URL and sha256 checksum ("URL sha256:HEX") of FreeBSD's
# BASIC-CLOUDINIT (UFS) VM image for a release and architecture.
#
#   scripts/cloud-image.sh RELEASE(15.1) ARCH(arm64|amd64)
#
# FreeBSD publishes the images xz-compressed, which Packer cannot read, so
# the Makefile unpacks the download. The checksum is that of the .xz file.
set -euo pipefail

release=$1 arch=$2
case $arch in arm64) farch=arm64-aarch64 dir=aarch64 ;; amd64) farch=amd64 dir=amd64 ;; *) echo "unsupported arch $arch" >&2; exit 2 ;; esac

base=https://download.freebsd.org/releases/VM-IMAGES/$release-RELEASE/$dir/Latest
xzfile=FreeBSD-$release-RELEASE-$farch-BASIC-CLOUDINIT-ufs.qcow2.xz
sum=$(curl -fsSL --retry 3 "$base/CHECKSUM.SHA256" | sed -n "s/^SHA256 ($xzfile) = \([0-9a-f]\{64\}\)$/\1/p")
[[ -n $sum ]] || { echo "no sha256 for $xzfile in $base/CHECKSUM.SHA256" >&2; exit 1; }

echo "$base/$xzfile sha256:$sum"
