#!/usr/bin/env bash
# Configure a Gentoo stage3 as a WSL2 distro (runs as root in a chroot, from
# ../../scripts/wsl2-rootfs.sh, which puts files/wsl2 and the shared files in
# /tmp/hako). WSL brings the kernel, the disk, the network and
# /etc/resolv.conf, so none of what base.sh does for a VM applies here.
set -euxo pipefail

printf 'BOX=hako/gentoo\nVERSION=%s\nIMAGE=%s\n' "$HAKO_VERSION" "$HAKO_IMAGE" > /etc/hako-release

# Binary packages by default, as in the VM boxes (see base.sh).
if ! grep -q getbinpkg /etc/portage/make.conf; then
  printf '\n# Added by hako: use the binhost in binrepos.conf when a package matches.\nFEATURES="${FEATURES} getbinpkg"\n' \
    >> /etc/portage/make.conf
fi

# sudo is not in a stage3. The ebuild repository is deleted again below, and so
# is Portage's keyring, which getuto makes here with a private key of its own.
rm -rf /etc/portage/gnupg
emerge-webrsync --quiet
emerge --quiet --noreplace app-admin/sudo

# The vagrant user. '*' is no password at all: nothing logs in with one here,
# and unlike the '!' that useradd leaves it doesn't lock SSH keys out.
useradd --create-home --uid 1000 --groups wheel --shell /bin/bash --comment Vagrant vagrant
usermod --password '*' vagrant
install -d -m 0750 /etc/sudoers.d
printf 'vagrant ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/vagrant
chmod 0440 /etc/sudoers.d/vagrant
visudo -cq
install -d -m 0700 -o vagrant -g vagrant /home/vagrant/.ssh
install -m 0600 -o vagrant -g vagrant /tmp/hako/authorized_keys /home/vagrant/.ssh/authorized_keys

# sshd is configured but not enabled: all WSL2 distros share one network
# namespace, so only one of them can have port 22. Whoever wants SSH picks a
# port and starts it. Host keys are made per distro, on its first start.
install -d -m 0755 /etc/ssh/sshd_config.d
printf 'UseDNS no\n' > /etc/ssh/sshd_config.d/10-hako.conf
grep -Eq '^Include /etc/ssh/sshd_config.d/' /etc/ssh/sshd_config ||
  sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
install -m 0644 /tmp/hako/hako-ssh-hostkeys.service /etc/systemd/system/hako-ssh-hostkeys.service
systemctl enable hako-ssh-hostkeys.service

install -m 0644 /tmp/hako/wsl.conf /etc/wsl.conf
install -m 0644 /tmp/hako/wsl-distribution.conf /etc/wsl-distribution.conf
install -D -m 0644 /tmp/hako/WSLInterop.conf /etc/binfmt.d/WSLInterop.conf

# wsl.exe sets LANG from the Windows display language, and a stage3 only has
# C.UTF-8. Others: add them to /etc/locale.gen and run locale-gen.
grep -qx 'en_US.UTF-8 UTF-8' /etc/locale.gen || echo 'en_US.UTF-8 UTF-8' >> /etc/locale.gen
locale-gen --quiet

# Units that get in the way of WSL:
# - firstboot waits at a console that nobody sees, and boot never ends.
# - resolved is asked first by nsswitch.conf and hangs on WSL's DNS proxy;
#   its sockets would start it again.
# - networkd would configure the interface that WSL already configured.
# - getty@tty1 has a console that nobody sees, and that all running distros
#   share: they take it from each other until the unit fails.
# - tmp.mount would hide WSLg's X11 socket in /tmp.
systemctl mask systemd-firstboot.service \
  systemd-resolved.service systemd-resolved-monitor.socket systemd-resolved-varlink.socket \
  systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service \
  getty@tty1.service tmp.mount

# Cleanup: per-distro identity, the ebuild repository, caches and logs.
# Portage trusts binary packages signed with the private key in its keyring, so
# no two distros may share one. The next emerge makes a new keyring.
rm -rf /etc/portage/gnupg
rm -rf /var/db/repos/gentoo /var/cache/distfiles/* /var/cache/binpkgs/* /var/cache/binhost/* /var/tmp/portage
rm -f /etc/machine-id /var/lib/dbus/machine-id /var/lib/systemd/random-seed /etc/ssh/ssh_host_*
: > /etc/machine-id
# WSL writes its own.
rm -f /etc/resolv.conf
find /var/log -type f -exec truncate -s 0 {} +
rm -rf /tmp/* /var/tmp/* /root/.bash_history

# What Microsoft asks of a distro: no password hashes, no kernel.
awk -F: '$2 ~ /^\$/ { print "password hash for " $1; bad = 1 } END { exit bad }' /etc/shadow
test -z "$(find /boot -name 'vmlinuz*' -o -name 'initramfs*' -o -name 'kernel*')"
