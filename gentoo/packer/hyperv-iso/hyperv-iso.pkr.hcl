# The Hyper-V box, built on Windows itself (amd64). It is the same box that
# ../hyperv.pkr.hcl makes on macOS and Linux, but there is no libvirt image to
# start from here: this boots the Gentoo cloud image on Hyper-V and runs both
# builds' scripts in one go. make build-hyperv prepares the disk, works out the
# network and packages the result.
#
# It has a directory of its own because Packer loads every template in a
# directory: next to the others, macOS and Linux would need this plugin too.
packer {
  required_version = ">= 1.9.0"
  required_plugins {
    hyperv = {
      source  = "github.com/hashicorp/hyperv"
      version = ">= 1.1.0"
    }
  }
}

variable "box_version" {
  type        = string
  description = "Date-based box version, e.g. 2026.11.22."
}

variable "cloud_image_url" {
  type        = string
  description = "Where the cloud image came from, for /etc/hako-release."
}

variable "source_disk" {
  type        = string
  description = "The cloud image as a VHDX (../../../scripts/hyperv-disk.sh)."
}

# The next four come from ../../../scripts/hyperv-network.ps1.
variable "switch_name" {
  type        = string
  description = "Hyper-V virtual switch of the build VM."
}

variable "address" {
  type        = string
  description = "IPv4 address of the build VM, with its prefix length."
}

variable "gateway" {
  type = string
}

variable "dns_servers" {
  type = list(string)
}

variable "cpus" {
  type    = number
  default = 2
}

variable "memory" {
  type    = number
  default = 2048
}

variable "vagrant_private_key" {
  type    = string
  default = "~/.vagrant.d/insecure_private_keys/vagrant.key.ed25519"
}

# Where the build VM lives while it runs. Not the shell's /tmp: Hyper-V runs as
# SYSTEM, which has no access to Cygwin's.
variable "temp_path" {
  type    = string
  default = env("LOCALAPPDATA")
}

source "hyperv-iso" "hyperv" {
  vm_name          = "hako-gentoo-amd64-hyperv"
  output_directory = "${path.root}/../../output-hyperv/build"
  temp_path        = "${var.temp_path}/Temp"

  # Not an ISO: the builder copies a .vhdx and uses it as the VM's disk. The
  # Makefile has checked the download it was made from.
  iso_url      = var.source_disk
  iso_checksum = "none"

  generation         = 2
  enable_secure_boot = false
  first_boot_device  = "SCSI:0:0"
  switch_name        = var.switch_name
  cpus               = var.cpus
  memory             = var.memory
  headless           = true

  # Only the disk is wanted; ../../../scripts/make-hyperv-box.sh does the rest.
  skip_export     = true
  skip_compaction = true

  # NoCloud seed for the build only (volume label must be "cidata"). Hyper-V
  # learns a VM's address from the KVP daemon, which this build has yet to
  # install, so the VM gets a fixed address and Packer is told what it is. The
  # key "e*" becomes the interface name that systemd-networkd matches.
  cd_files = ["${path.root}/../../cloud-init/meta-data", "${path.root}/../../cloud-init/user-data"]
  cd_content = {
    "network-config" = yamlencode({
      version = 2
      ethernets = {
        "e*" = {
          addresses   = [var.address]
          routes      = [{ to = "0.0.0.0/0", via = var.gateway }]
          nameservers = { addresses = var.dns_servers }
        }
      }
    })
  }
  cd_label = "cidata"

  communicator         = "ssh"
  ssh_host             = split("/", var.address)[0]
  ssh_username         = "vagrant"
  ssh_private_key_file = pathexpand(var.vagrant_private_key)
  ssh_timeout          = "10m"
  shutdown_command     = "sudo shutdown -P now"
}

build {
  name    = "hako-hyperv"
  sources = ["source.hyperv-iso.hyperv"]

  provisioner "shell" {
    inline = ["mkdir -p /tmp/hako"]
  }

  provisioner "file" {
    sources = [
      "${path.root}/../../files/99-hako-ethernet.network",
      "${path.root}/../../files/99-hako.cfg",
      "${path.root}/../../files/ds-identify.cfg",
      "${path.root}/../../files/hako-ssh-hostkeys.service",
      "${path.root}/../../files/hyperv/60-hako-hyperv.rules",
      "${path.root}/../../files/hyperv/hv-kvp-daemon.service",
      "${path.root}/../../files/hyperv/hv-vss-daemon.service",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    execute_command  = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    environment_vars = ["HAKO_IMAGE=${var.cloud_image_url}", "HAKO_VERSION=${var.box_version}"]
    scripts = [
      # As in ../build.pkr.hcl, then as in ../hyperv.pkr.hcl.
      "${path.root}/../../scripts/base.sh",
      "${path.root}/../../scripts/hyperv.sh",
      "${path.root}/../../../scripts/hyperv-guest.sh",
      "${path.root}/../../scripts/cleanup.sh",
    ]
  }
}
