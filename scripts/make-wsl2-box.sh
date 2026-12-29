#!/usr/bin/env bash
# Package a WSL2 Vagrant box from a finished .wsl image.
#
#   scripts/make-wsl2-box.sh IMAGE.wsl ARCH VAGRANTFILE OUT.box
#
# The box holds metadata.json (provider "wsl2"), the box's Vagrantfile and
# box.wsl, the image as wsl --import and wsl --install --from-file take it.
set -euo pipefail

if [ "$#" -ne 4 ]; then
  echo "usage: $0 <wsl-image> <arch> <vagrantfile> <output-box>" >&2
  exit 1
fi

IMAGE="$1"
ARCH="$2"
VAGRANTFILE="$3"
OUT_BOX="$4"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

mkdir -p "$(dirname "$OUT_BOX")"

cp "$IMAGE" "$WORK_DIR/box.wsl"
cp "$VAGRANTFILE" "$WORK_DIR/Vagrantfile"
cat > "$WORK_DIR/metadata.json" <<JSON
{
  "provider": "wsl2",
  "architecture": "${ARCH}"
}
JSON

# A plain tar: box.wsl is compressed already, and Vagrant takes either.
tar -C "$WORK_DIR" -cf "$OUT_BOX" metadata.json Vagrantfile box.wsl
echo "Built WSL2 box: $OUT_BOX"
