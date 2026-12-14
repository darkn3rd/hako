#!/usr/bin/env bash
# Package a vagrant-vz box (raw box.img + metadata.json + Vagrantfile) from
# a finished qcow2 image.
#
#   scripts/make-vz-box.sh IMAGE.qcow2 ARCH VAGRANTFILE OUT.box
set -euo pipefail

if [ "$#" -ne 4 ]; then
  echo "usage: $0 <qcow2-image> <arch> <vagrantfile> <output-box>" >&2
  exit 1
fi

SRC_QCOW2="$1"
ARCH="$2"
VAGRANTFILE="$3"
OUT_BOX="$4"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

mkdir -p "$(dirname "$OUT_BOX")"

qemu-img convert -f qcow2 -O raw "$SRC_QCOW2" "$WORK_DIR/box.img"
cp "$VAGRANTFILE" "$WORK_DIR/Vagrantfile"
cat > "$WORK_DIR/metadata.json" <<JSON
{
  "provider": "vz",
  "architecture": "${ARCH}"
}
JSON

tar -C "$WORK_DIR" -czf "$OUT_BOX" metadata.json Vagrantfile box.img
echo "Built VZ box: $OUT_BOX"
