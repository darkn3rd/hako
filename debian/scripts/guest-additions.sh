#!/usr/bin/env bash
# What the VirtualBox Guest Additions need to build their kernel modules
# (../scripts/vbox-guest-additions.sh installs them next). Build tools and
# the headers metapackage stay installed so the modules rebuild when the
# guest kernel is upgraded.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

case $(uname -m) in
  aarch64) headers=linux-headers-arm64 ;;
  *)       headers=linux-headers-amd64 ;;
esac
apt-get update
apt-get install -y --no-install-recommends build-essential dkms bzip2 \
  "linux-headers-$(uname -r)" "$headers"
