#!/usr/bin/env bash
# Turn a qcow2 cloud image into a disk that Hyper-V boots, for building a
# Hyper-V box on Windows (MSYS2 or Cygwin). The image itself isn't changed.
#
#   scripts/hyperv-disk.sh IMAGE.qcow2 SIZE(e.g. 64G) OUT.vhdx
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <qcow2-image> <disk-size> <output-vhdx>" >&2
  exit 2
fi
image=$(cygpath -am "$1") size=$2 out=$(cygpath -am "$3")

mkdir -p "$(dirname "$3")"
# Packer's Hyper-V builder can't grow a disk it is given, so do that here, in
# an overlay that leaves the image alone.
qemu-img create -q -f qcow2 -F qcow2 -b "$image" "$out.qcow2" "$size"
qemu-img convert -O vhdx -o subformat=dynamic,block_size=1M "$out.qcow2" "$out"
rm -f "$3.qcow2"

# qemu-img writes an NTFS sparse file, and Hyper-V refuses to use one.
MSYS2_ARG_CONV_EXCL='*' fsutil.exe sparse setflag "$(cygpath -aw "$3")" 0
echo "Hyper-V disk: $3"
