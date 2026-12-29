#!/usr/bin/env bash
# Print the URL and sha256 checksum ("URL sha256:HEX") of the latest Arch
# Linux (arch-boxes) cloud image, which is amd64 only.
#
#   scripts/cloud-image.sh
#
# The image is rebuilt regularly under the same URL, so the checksum, from
# its .SHA256 file, is what says which build it is.
set -euo pipefail

file=Arch-Linux-x86_64-cloudimg.qcow2
url=https://geo.mirror.pkgbuild.com/images/latest/$file
sum=$(curl -fsSL --retry 3 "$url.SHA256" | awk -v f="$file" '$2 == f { print $1 }')
[[ $sum =~ ^[0-9a-f]{64}$ ]] || { echo "no sha256 for $file in $url.SHA256" >&2; exit 1; }

echo "$url sha256:$sum"
