#!/usr/bin/env bash
# Docker layer for hako/ubuntu-26.04-docker (runs as root on the finished
# base image): Docker CE with buildx and compose, sshd forwarding so the host
# can reach the Docker socket, Rosetta for amd64 containers, and growing the
# root disk when the VM's disk is made larger.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_SUSPEND=1

apt-get update
apt-get install -y --no-install-recommends ca-certificates cloud-guest-utils curl

# Docker's apt repository.
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
. /etc/os-release
cat > /etc/apt/sources.list.d/docker.sources <<SOURCES
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
Architectures: $(dpkg --print-architecture)
SOURCES

apt-get update
apt-get install -y --no-install-recommends \
  containerd.io docker-ce docker-ce-cli docker-buildx-plugin docker-compose-plugin
usermod -aG docker vagrant

# Socket and TCP forwarding over SSH.
install -m 0644 /tmp/hako/20-hako-forwarding.conf /etc/ssh/sshd_config.d/20-hako-forwarding.conf
sshd -t

# Rosetta (vz on Apple Silicon) and root disk growth.
install -d -m 0755 /usr/local/libexec
for unit in hako-rosetta hako-growpart; do
  install -m 0755 "/tmp/hako/$unit.sh" "/usr/local/libexec/$unit.sh"
  install -m 0644 "/tmp/hako/$unit.service" "/etc/systemd/system/$unit.service"
done

systemctl daemon-reload
systemctl enable containerd.service docker.service hako-rosetta.service hako-growpart.service
