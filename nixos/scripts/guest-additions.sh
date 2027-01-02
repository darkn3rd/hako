#!/usr/bin/env bash
# VirtualBox guest support, from NixOS itself: on x86_64 the box enables
# virtualisation.virtualbox.guest (vboxguest, vboxsf, VBoxService) in
# hako-provider.nix and rebuilds. The modules are the kernel's own, not
# VirtualBox's (see the comment in the file below). Linux has no VirtualBox
# guest modules on arm64, so there the box's Vagrantfile uses rsync for the
# shared folder.
set -euxo pipefail

case $(uname -m) in
  x86_64)
    cat > /etc/nixos/hako-provider.nix <<'NIX'
# What differs between the hako libvirt and VirtualBox boxes
# (/etc/nixos/hako-provider.nix). This is the VirtualBox box.
{ ... }:

{
  virtualisation.virtualbox.guest.enable = true;
  # Use the vboxguest and vboxsf drivers in the kernel. VirtualBox's own
  # vboxguest releases an RCU lock it never took, which hangs some boots:
  # https://github.com/VirtualBox/virtualbox/issues/940
  virtualisation.virtualbox.guest.use3rdPartyModules = false;
}
NIX
    nixos-rebuild switch
    modinfo vboxsf vboxguest ;;
  *) echo "no VirtualBox guest modules on $(uname -m); synced folders use rsync" ;;
esac
