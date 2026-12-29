#!/usr/bin/env bash
# Print the URL and sha256 checksum ("URL sha256:HEX") of the current Ubuntu
# release cloud image for a version and architecture.
#
#   scripts/cloud-image.sh VERSION(26.04) ARCH(arm64|amd64)
#
# Ubuntu rebuilds the image under the same URL, so the checksum, from the
# release's SHA256SUMS, is what says which build it is.
set -euo pipefail

version=$1 arch=$2
case $arch in arm64|amd64) ;; *) echo "unsupported arch $arch" >&2; exit 2 ;; esac

base=https://cloud-images.ubuntu.com/releases/$version/release
file=ubuntu-$version-server-cloudimg-$arch.img
sum=$(curl -fsSL --retry 3 "$base/SHA256SUMS" | awk -v f="*$file" '$2 == f { print $1 }')
[[ $sum =~ ^[0-9a-f]{64}$ ]] || { echo "no sha256 for $file in $base/SHA256SUMS" >&2; exit 1; }

echo "$base/$file sha256:$sum"
