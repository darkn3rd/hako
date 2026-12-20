# VirtualBox box (x86 only). Input is the finished
# libvirt image, converted to a VMDK inside an OVF by scripts/make-vbox-ovf.sh
# (Packer cannot import a qcow2 into VirtualBox itself). The image already has
# the vagrant user and a clean cloud-init state, so this build only adds the
# guest utilities. Arch's kernel already has the vboxguest/vboxsf modules, so
# scripts/guest-additions.sh installs virtualbox-guest-utils-nox from the
# repos instead of running the Guest Additions ISO.
source "virtualbox-ovf" "virtualbox" {
  source_path      = "${path.root}/../${var.vbox_ovf}"
  vm_name          = local.vm_name
  output_directory = "${path.root}/../output-virtualbox"
  headless         = true

  guest_additions_mode = "disable"

  vboxmanage = [
    ["modifyvm", "{{ .Name }}", "--cpus", "${var.cpus}", "--memory", "${var.memory}"],
  ]
  # Ship a blank UEFI variable store. After the build's boot it holds Boot####
  # entries for this VM's disk and NIC. `vagrant up` clones the disk (new
  # serial) but keeps the box's MAC, so the firmware drops the stale disk entry
  # and re-adds it after the still-valid PXE entries: every first boot then sits
  # through PXE over IPv4 and IPv6 (about two minutes) before the disk. A blank
  # store makes the firmware enumerate the boot options afresh, disk first.
  vboxmanage_post = [
    ["modifynvram", "{{ .Name }}", "inituefivarstore"],
  ]

  communicator         = "ssh"
  ssh_username         = "vagrant"
  ssh_private_key_file = pathexpand(var.vagrant_private_key)
  ssh_timeout          = "10m"
  shutdown_command     = "sudo shutdown -P now"
}
