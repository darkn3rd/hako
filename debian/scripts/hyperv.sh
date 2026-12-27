#!/usr/bin/env bash
# Hyper-V guest packages (runs as root, Hyper-V build only). The drivers are
# in Debian's kernel; ../../scripts/hyperv-guest.sh, which runs next, puts
# them in the initramfs.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

# hyperv-daemons: the KVP daemon reports the VM's IP address to Hyper-V.
# cifs-utils: Vagrant's shared folders on Hyper-V are SMB mounts.
apt-get update
apt-get install -y --no-install-recommends hyperv-daemons cifs-utils
systemctl enable hv-kvp-daemon.service
