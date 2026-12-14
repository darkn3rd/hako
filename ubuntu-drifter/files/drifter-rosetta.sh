#!/usr/bin/env bash
# Mount Apple Rosetta virtiofs share (if attached) and register binfmt_misc
# with the :OCF (fix-binary) flag so amd64 containers run transparently.
set -euo pipefail

MOUNT_POINT="/mnt/rosetta"
ROSETTA_BIN="${MOUNT_POINT}/rosetta"
BINFMT_DIR="/proc/sys/fs/binfmt_misc"
ENTRY="${BINFMT_DIR}/rosetta"

mkdir -p "${MOUNT_POINT}"

if ! mountpoint -q "${MOUNT_POINT}"; then
  if ! mount -t virtiofs rosetta "${MOUNT_POINT}" 2>/dev/null; then
    echo "drifter-rosetta: virtiofs tag 'rosetta' not attached; skipping."
    exit 0
  fi
fi

if [ ! -x "${ROSETTA_BIN}" ]; then
  echo "drifter-rosetta: ${ROSETTA_BIN} not found; skipping."
  exit 0
fi

if [ ! -f "${BINFMT_DIR}/register" ]; then
  mount -t binfmt_misc binfmt_misc "${BINFMT_DIR}" || true
fi

if [ ! -e "${ENTRY}" ]; then
  echo ':rosetta:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/mnt/rosetta/rosetta:OCF' \
    > "${BINFMT_DIR}/register"
  echo "drifter-rosetta: registered binfmt_misc handler with :OCF."
fi
