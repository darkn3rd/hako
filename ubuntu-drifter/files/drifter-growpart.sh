#!/usr/bin/env bash
# Expand the root partition and ext4 filesystem on boot when the virtual disk
# has been grown (e.g. via vz.disk_size), since hako disables cloud-init when
# no NoCloud seed is attached.
set -euo pipefail

ROOT_SRC="$(findmnt -n -o SOURCE /)"
[ -b "${ROOT_SRC}" ] || exit 0

PARENT_NAME="$(lsblk -no pkname "${ROOT_SRC}" | head -n1)"
PART_NUM="$(cat "/sys/class/block/$(basename "${ROOT_SRC}")/partition" 2>/dev/null || true)"

if [ -n "${PARENT_NAME}" ] && [ -n "${PART_NUM}" ] && command -v growpart >/dev/null 2>&1; then
  # growpart exits 1 when the partition is already at maximum size (NOCHANGE).
  growpart "/dev/${PARENT_NAME}" "${PART_NUM}" || true
fi

if command -v resize2fs >/dev/null 2>&1; then
  resize2fs "${ROOT_SRC}" || true
fi
