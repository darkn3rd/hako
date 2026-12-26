# Hyper-V box (amd64). Packer's hyperv builders run only on Windows, so this
# layer boots the finished libvirt image under QEMU, as is and without a
# cloud-init seed (the vagrant user, DHCP on every NIC and per-VM SSH host
# keys are already in it), and adds what a Hyper-V guest needs: the KVP
# daemon and SMB mounts (scripts/hyperv.sh) and the VMBus drivers in the
# initramfs (../scripts/hyperv-guest.sh). The libvirt image is only copied,
# never changed. make build-hyperv then packages the result with
# ../scripts/make-hyperv-box.sh.
variable "base_image" {
  type        = string
  description = "The finished libvirt qcow2 (make build-libvirt's output)."
  default     = "output-libvirt/hako-gentoo-amd64.qcow2"
}

variable "base_checksum" {
  type        = string
  description = "sha256:<hex> of base_image (the Makefile computes it)."
  default     = "none"
}

source "qemu" "hyperv" {
  vm_name          = "${local.vm_name}-hyperv.qcow2"
  output_directory = "${path.root}/../output-hyperv"

  iso_url      = "${path.root}/../${var.base_image}"
  iso_checksum = var.base_checksum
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

  communicator         = "ssh"
  ssh_username         = "vagrant"
  ssh_private_key_file = pathexpand(var.vagrant_private_key)
  ssh_timeout          = "10m"
  shutdown_command     = "sudo shutdown -P now"
}

build {
  name    = "hako-hyperv"
  sources = ["source.qemu.hyperv"]

  provisioner "shell" {
    inline = ["mkdir -p /tmp/hako"]
  }

  provisioner "file" {
    sources = [
      "${path.root}/../files/hyperv/60-hako-hyperv.rules",
      "${path.root}/../files/hyperv/hv-kvp-daemon.service",
      "${path.root}/../files/hyperv/hv-vss-daemon.service",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts = [
      "${path.root}/../scripts/hyperv.sh",
      "${path.root}/../../scripts/hyperv-guest.sh",
      # Booting the base gave it a machine-id, host keys and logs: reset them.
      "${path.root}/../scripts/cleanup.sh",
    ]
  }
}
