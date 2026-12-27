# hako/ubuntu-26.04-docker: the finished libvirt image (source.qemu.libvirt's
# output) with Docker added. It boots that image as is, without a cloud-init
# seed: the base box already has the vagrant user and Vagrant's insecure
# keys, DHCP on every NIC, and per-VM SSH host keys. make build VARIANT=docker
# runs it and packages the result as a vz box. hyperv.pkr.hcl uses the two
# variables below as well.
variable "base_image" {
  type        = string
  description = "The finished base qcow2 (make build-libvirt's output)."
  default     = "output-libvirt/hako-ubuntu-26.04-arm64.qcow2"
}

variable "base_checksum" {
  type        = string
  description = "sha256:<hex> of base_image (the Makefile computes it)."
  default     = "none"
}

source "qemu" "docker" {
  vm_name          = "${local.vm_name}-docker.qcow2"
  output_directory = "${path.root}/../output-docker"

  iso_url      = "${path.root}/../${var.base_image}"
  iso_checksum = var.base_checksum
  disk_image   = true
  disk_size    = var.disk_size
  format       = "qcow2"

  qemu_binary  = local.cfg.qemu_binary
  machine_type = local.cfg.machine_type
  accelerator  = var.accelerator
  cpu_model    = "host"
  cpus         = var.cpus
  memory       = var.memory
  efi_boot          = true
  efi_firmware_code = "${var.qemu_share_dir}/${local.cfg.efi_code}"
  efi_firmware_vars = "${var.qemu_share_dir}/${local.cfg.efi_vars}"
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
  name    = "hako-docker"
  sources = ["source.qemu.docker"]

  provisioner "shell" {
    inline = ["mkdir -p /tmp/hako"]
  }

  provisioner "file" {
    sources = [
      "${path.root}/../files/docker/20-hako-forwarding.conf",
      "${path.root}/../files/docker/hako-rosetta.sh",
      "${path.root}/../files/docker/hako-rosetta.service",
      "${path.root}/../files/docker/hako-growpart.sh",
      "${path.root}/../files/docker/hako-growpart.service",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts = [
      "${path.root}/../scripts/docker.sh",
      # Booting the base gave it a machine-id, host keys and logs: reset them.
      "${path.root}/../scripts/cleanup.sh",
    ]
  }
}
