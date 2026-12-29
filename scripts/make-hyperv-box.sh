#!/usr/bin/env bash
# Package a Hyper-V Vagrant box from a finished qcow2 or VHDX image: a dynamic VHDX,
# a VM configuration, metadata.json and the box's Vagrantfile. Needs only
# qemu-img, so it runs on the host that built the image: a Mac, Linux, or
# Windows (MSYS2 or Cygwin), where the image is a VHDX.
#
#   scripts/make-hyperv-box.sh IMAGE ARCH VAGRANTFILE OUT.box VM_NAME
#
# Vagrant's Hyper-V provider takes a .vmcx (binary, written by Hyper-V) or an
# .xml configuration. For .xml it creates a new VM itself and reads only the
# elements below (New-VagrantVMXML in Vagrant's VagrantVM.psm1), so there is
# nothing here that needs a Windows host. The type attributes are required:
# without them PowerShell turns the elements into plain strings, and Vagrant
# finds no value in them.
set -euo pipefail

if [ "$#" -ne 5 ]; then
  echo "usage: $0 <qcow2-or-vhdx-image> <arch> <vagrantfile> <output-box> <vm-name>" >&2
  exit 1
fi

SRC_IMAGE="$1"
ARCH="$2"
VAGRANTFILE="$3"
OUT_BOX="$4"
VM_NAME="$5"

if [ "$ARCH" != amd64 ]; then
  echo "Hyper-V boxes are amd64 only (got $ARCH)" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

case "$SRC_IMAGE" in *.vhdx) format=vhdx ;; *) format=qcow2 ;; esac
# qemu-img is a native program on Windows, and Cygwin converts no arguments.
case $(uname -s) in
  MSYS*|MINGW*|CYGWIN*) host_path() { cygpath -am "$1"; } ;;
  *) host_path() { printf '%s\n' "$1"; } ;;
esac

mkdir -p "$(dirname "$OUT_BOX")" "$WORK_DIR/Virtual Machines" "$WORK_DIR/Virtual Hard Disks"

# 1 MiB blocks, as Microsoft recommends for Linux file systems on a dynamic
# VHDX: they scatter small writes, and each one allocates a whole block
# (qemu-img would pick 16 MiB for a disk of this size).
qemu-img convert -f "$format" -O vhdx -o subformat=dynamic,block_size=1M \
  "$(host_path "$SRC_IMAGE")" "$(host_path "$WORK_DIR/Virtual Hard Disks/$VM_NAME.vhdx")"

cp "$VAGRANTFILE" "$WORK_DIR/Vagrantfile"
cat > "$WORK_DIR/metadata.json" <<JSON
{
  "provider": "hyperv",
  "architecture": "${ARCH}"
}
JSON

# subtype 1 is Generation 2 (UEFI, everything on VMBus). A controller whose
# parent has a ChannelInstanceGuid is SCSI, the only kind Generation 2 has.
# Secure Boot is off: Gentoo's boot loader and kernel are not signed, and one
# setting for every distro keeps the boxes alike.
cat > "$WORK_DIR/Virtual Machines/$VM_NAME.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <properties>
    <name type="string">${VM_NAME}</name>
    <subtype type="integer">1</subtype>
  </properties>
  <settings>
    <processors>
      <count type="integer">2</count>
    </processors>
    <memory>
      <bank>
        <dynamic_memory_enabled type="bool">False</dynamic_memory_enabled>
        <size type="integer">2048</size>
        <reservation type="integer">2048</reservation>
        <limit type="integer">2048</limit>
      </bank>
    </memory>
  </settings>
  <firmware>
    <boot>
      <device0 type="string">HardDrive</device0>
    </boot>
    <secure_boot_enabled type="bool">False</secure_boot_enabled>
  </firmware>
  <scsi>
    <ChannelInstanceGuid type="string">{00000000-0000-0000-0000-000000000000}</ChannelInstanceGuid>
    <controller0>
      <drive0>
        <pathname type="string">${VM_NAME}.vhdx</pathname>
        <type type="string">VHD</type>
      </drive0>
    </controller0>
  </scsi>
</configuration>
XML

# Store the VHDX in full: Hyper-V refuses one stored as an NTFS sparse file.
# GNU tar does that unless given -S, but bsdtar (macOS) looks for holes by
# default and has to be told not to. bsdtar also stores extended attributes
# (com.apple.provenance on every file), which mean nothing on Windows.
set --
case $(tar --version) in *bsdtar*) set -- --no-read-sparse --no-xattrs ;; esac
# COPYFILE_DISABLE: macOS's tar would otherwise add ._* files for extended
# attributes, and Vagrant takes the first *.xml it finds as the VM.
COPYFILE_DISABLE=1 tar "$@" -C "$WORK_DIR" -czf "$OUT_BOX" \
  metadata.json Vagrantfile "Virtual Machines" "Virtual Hard Disks"
echo "Built Hyper-V box: $OUT_BOX"
