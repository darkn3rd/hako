#!/usr/bin/env bash
# Install containerd + Docker CE + buildx/compose, configure sshd StreamLocal
# forwarding, and enable Rosetta + growpart boot units.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_SUSPEND=1

apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates \
  cloud-guest-utils \
  curl \
  e2fsprogs \
  gnupg \
  uidmap

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

# shellcheck source=/dev/null
. /etc/os-release
CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME}}"
ARCH="$(dpkg --print-architecture)"

cat > /etc/apt/sources.list.d/docker.sources <<SOURCES
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${CODENAME}
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
Architectures: ${ARCH}
SOURCES

apt-get update
apt-get install -y --no-install-recommends \
  containerd.io \
  docker-ce \
  docker-ce-cli \
  docker-buildx-plugin \
  docker-compose-plugin

usermod -aG docker vagrant

# sshd StreamLocal + TCP forwarding
install -d -m 0755 /etc/ssh/sshd_config.d
install -m 0644 /tmp/hako/20-drifter.conf /etc/ssh/sshd_config.d/20-drifter.conf
sshd -t

# Rosetta binfmt_misc + root disk growpart units
install -d -m 0755 /usr/local/libexec
install -m 0755 /tmp/hako/drifter-rosetta.sh /usr/local/libexec/drifter-rosetta.sh
install -m 0644 /tmp/hako/drifter-rosetta.service /etc/systemd/system/drifter-rosetta.service

install -m 0755 /tmp/hako/drifter-growpart.sh /usr/local/libexec/drifter-growpart.sh
install -m 0644 /tmp/hako/drifter-growpart.service /etc/systemd/system/drifter-growpart.service

systemctl daemon-reload
systemctl enable containerd.service docker.service drifter-growpart.service drifter-rosetta.service
