#!/usr/bin/env bash
# Hyper-V guest packages (runs as root, Hyper-V build only). The drivers are
# in Ubuntu's kernel; ../../scripts/hyperv-guest.sh, which runs next, puts
# them in the initramfs.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_SUSPEND=1

# The KVP daemon, which reports the VM's IP address to Hyper-V, is built per
# kernel: /usr/sbin/hv_kvp_daemon runs the one for the running kernel. So
# install it for this kernel, and the metapackage for kernel updates.
# cifs-utils: Vagrant's shared folders on Hyper-V are SMB mounts.
apt-get update
apt-get install -y --no-install-recommends \
  "linux-cloud-tools-$(uname -r)" linux-cloud-tools-virtual cifs-utils
systemctl enable hv-kvp-daemon.service
