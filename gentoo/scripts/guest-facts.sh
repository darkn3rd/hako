#!/bin/sh
# Print facts about the running guest as "hako-fact: KEY=VALUE" lines, which
# scripts/run-log records with the run (make build, test and fixtures-test).
# Runs in the guest: as a Packer provisioner, and over vagrant ssh in
# test-box.sh and scripts/fixtures. Never fails, so it can run before the
# checks and a failed run still has the facts.
echo "hako-fact: kernel=$(uname -r)"
if [ -d /sys/firmware/efi ]; then echo "hako-fact: firmware=uefi"; else echo "hako-fact: firmware=bios"; fi
sed -n 's/^IMAGE=/hako-fact: image=/p' /etc/hako-release 2>/dev/null || true
v=$(/sbin/modinfo -F version vboxsf 2>/dev/null) && echo "hako-fact: guest_additions=$v"
# The boot time, once systemd reports the boot as finished.
systemctl is-system-running --wait >/dev/null 2>&1 || true
t=$(systemd-analyze time 2>/dev/null | sed -n 's/.*= //p' | head -n 1) && [ -n "$t" ] &&
  echo "hako-fact: boot_time=$t"
true
