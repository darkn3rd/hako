#!/usr/bin/env bash
# Stop unless IMAGE is the disk inside the libvirt box BOX. output-libvirt
# holds only the last image built, while boxes/ can hold libvirt boxes of
# several versions: without this, a box made from that image could be given
# another version's name.
#
#   scripts/check-libvirt-image.sh IMAGE.qcow2 LIBVIRT.box VERSION
set -eu

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <qcow2-image> <libvirt-box> <version>" >&2
  exit 1
fi

IMAGE="$1"
BOX="$2"
VERSION="$3"

if [ ! -f "$BOX" ]; then
  echo "the hyperv box is made from the libvirt image of the same VERSION, and there is no $BOX: run make build-libvirt VERSION=$VERSION first, or pass the VERSION of the libvirt box you have" >&2
  exit 1
fi

# Packer stores the image in the box unchanged, as box_0.img. No pipefail:
# cmp stops at the first difference, and tar then fails to write the rest.
if ! tar -xOzf "$BOX" box_0.img 2>/dev/null | cmp -s - "$IMAGE"; then
  echo "$IMAGE is not the image in $BOX (it was probably built as another VERSION): pass the VERSION it was built as, or run make build-libvirt VERSION=$VERSION to build a new one" >&2
  exit 1
fi
