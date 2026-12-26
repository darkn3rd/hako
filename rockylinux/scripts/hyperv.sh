#!/usr/bin/env bash
# Hyper-V guest packages (runs as root, Hyper-V build only). The drivers are
# in the RHEL kernel; ../../scripts/hyperv-guest.sh, which runs next, puts
# them in the initramfs.
set -euxo pipefail

# hypervkvpd reports the VM's IP address to Hyper-V, and hypervvssd freezes
# the file systems for host backups. Nothing to enable: udev rules start
# them when their VMBus devices appear, and the units have no [Install].
# cifs-utils: Vagrant's shared folders on Hyper-V are SMB mounts.
dnf -y install hypervkvpd hypervvssd cifs-utils
