#!/usr/bin/env bash
# What the VirtualBox Guest Additions need to build their kernel modules
# (../scripts/vbox-guest-additions.sh installs them next). Build tools and
# kernel headers stay installed so the modules rebuild when the guest kernel
# is upgraded.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_SUSPEND=1

apt-get update
apt-get install -y --no-install-recommends build-essential dkms bzip2 \
  "linux-headers-$(uname -r)" linux-headers-generic
