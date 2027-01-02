# libvirt box (used by vagrant-qemu and vagrant-libvirt), built from Rocky
# Linux's GenericCloud Base image with QEMU (HVF or KVM), arm64 or amd64 to match
# the host
source "qemu" "libvirt" {
  vm_name          = "${local.vm_name}.qcow2"
  output_directory = "${path.root}/../output-libvirt"

  # The cloud image *is* the disk; Packer copies it and grows it.
  iso_url      = var.cloud_image_file != "" ? var.cloud_image_file : var.cloud_image_url
  iso_checksum = var.cloud_image_checksum
  disk_image   = true
  disk_size    = var.disk_size
  format       = "qcow2"

  qemu_binary       = local.cfg.qemu_binary
  machine_type      = local.cfg.machine_type
  accelerator       = var.accelerator
  cpu_model         = local.cpu_model
  cpus              = var.cpus
  memory            = var.memory
  efi_boot          = true
  efi_firmware_code = local.efi_code_path
  efi_firmware_vars = local.efi_vars_path
  efi_drop_efivars  = true

  net_device         = "virtio-net-pci"
  disk_interface     = "virtio"
  disk_discard       = "unmap"
  disk_detect_zeroes = "unmap"
  disk_compression   = true
  headless           = true
  display            = "none"
  # No boot_command, so VNC is not needed. On Intel Macs, QEMU 11.0.1 with
  # HVF aborts when a VNC client makes it refresh the VGA screen.
  # disable_vnc only stops Packer from connecting; the plugin still passes
  # QEMU -vnc <addr>:<n>. Overriding that with -vnc none leaves no VNC port
  # open at all. (Packer still prints a vnc:// address: nothing listens.)
  disable_vnc = true
  qemuargs    = [["-vnc", "none"]]

  # NoCloud seed for the build only (volume label must be "cidata").
  cd_files        = ["${path.root}/../cloud-init/meta-data", "${path.root}/../cloud-init/user-data"]
  cd_label        = "cidata"
  cdrom_interface = local.cfg.cdrom_if

  communicator         = "ssh"
  ssh_username         = "vagrant"
  ssh_private_key_file = pathexpand(var.vagrant_private_key)
  ssh_timeout          = "10m"
  shutdown_command     = "sudo shutdown -P now"
}
