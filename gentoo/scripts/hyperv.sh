#!/usr/bin/env bash
# Hyper-V guest support (runs as root, Hyper-V build only).
#
# The image's kernel (sys-kernel/gentoo-kernel) already has the Hyper-V and
# CIFS drivers as modules, so it stays; ../../scripts/hyperv-guest.sh, which
# runs next, puts the ones needed to boot in the initramfs. Gentoo has no
# package for the guest daemons, though. They are part of the kernel source
# (tools/hv), so build them from sys-kernel/gentoo-sources: ebuild fetches
# it, checks it against the Manifest and unpacks it without installing it.
# (The daemons negotiate their protocol version, so the source need not
# match the running kernel exactly.)
set -euxo pipefail

# Portage needs the ebuild repository; the image ships none (cleanup.sh
# deletes it again, with the downloads).
emerge-webrsync --quiet

# Vagrant's shared folders on Hyper-V are SMB mounts. mount.cifs needs neither
# default flag turned off here: acl depends on all of Samba, which the binhost
# doesn't have for this profile, and ads on Kerberos. The setting stays in the
# box, or the next upgrade there would compile Samba.
install -d -m 0755 /etc/portage/package.use
cat > /etc/portage/package.use/hako-hyperv <<'EOF'
# Added by hako: mounting SMB shares needs neither Samba nor Kerberos.
net-fs/cifs-utils -acl -ads
EOF
installed() { (cd /var/db/pkg && printf '=%s\n' */* | LC_ALL=C sort); }
before=$(installed)
emerge --quiet net-fs/cifs-utils
# Of the packages that added, remove those only needed to build it (docutils
# and its dependencies). --depclean keeps any that something still needs, but
# not cifs-utils itself if it is named here. With no package named it would
# clean the whole system, so skip it when nothing was added.
mapfile -t added < <(LC_ALL=C comm -13 <(echo "$before") <(installed) | grep -v '^=net-fs/cifs-utils-')
if [ "${#added[@]}" -gt 0 ]; then
  emerge --depclean --with-bdeps=n --quiet "${added[@]}"
fi
command -v mount.cifs

cpv=$(portageq best_visible / sys-kernel/gentoo-sources)
[ -n "$cpv" ] || { echo "no visible sys-kernel/gentoo-sources" >&2; exit 1; }
pf=${cpv#*/}
work=$(portageq envvar PORTAGE_TMPDIR)/portage/sys-kernel/$pf
ebuild "$(portageq get_repo_path / gentoo)/sys-kernel/gentoo-sources/$pf.ebuild" clean prepare
hv=$(echo "$work"/work/linux-*/tools/hv)
[ -f "$hv/hv_kvp_daemon.c" ] || { echo "no tools/hv in $cpv" >&2; exit 1; }
make -C "$hv" hv_kvp_daemon hv_vss_daemon

# The KVP daemon reports the VM's IP address to Hyper-V, and runs the two
# scripts to report its DNS servers and whether it uses DHCP. The VSS daemon
# freezes the file systems for host backups. (Left out: hv_set_ifconfig,
# which writes Red Hat network files.)
install -m 0755 "$hv/hv_kvp_daemon" "$hv/hv_vss_daemon" /usr/sbin/
install -d -m 0755 /usr/libexec/hypervkvpd
for s in hv_get_dhcp_info hv_get_dns_info; do
  install -m 0755 "$hv/$s.sh" "/usr/libexec/hypervkvpd/$s"
done
rm -rf "$work"

# udev starts the daemons when their VMBus devices appear, so they never run
# on another hypervisor.
install -m 0644 /tmp/hako/hv-kvp-daemon.service /etc/systemd/system/hv-kvp-daemon.service
install -m 0644 /tmp/hako/hv-vss-daemon.service /etc/systemd/system/hv-vss-daemon.service
install -m 0644 /tmp/hako/60-hako-hyperv.rules /etc/udev/rules.d/60-hako-hyperv.rules
