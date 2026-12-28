build {
  name = "hako"
  sources = [
    "source.qemu.libvirt",
    "source.virtualbox-ovf.virtualbox",
  ]

  # --- libvirt: configure the fresh cloud image -------------------------
  provisioner "shell" {
    only   = ["qemu.libvirt"]
    inline = ["mkdir -p /tmp/hako"]
  }

  provisioner "file" {
    only = ["qemu.libvirt"]
    sources = [
      "${path.root}/../files/99-hako-ethernet.network",
      "${path.root}/../files/99-hako.cfg",
      "${path.root}/../files/ds-identify.cfg",
      "${path.root}/../files/hako-ssh-hostkeys.service",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    only             = ["qemu.libvirt"]
    execute_command  = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    environment_vars = ["HAKO_IMAGE=${var.cloud_image_url}", "HAKO_VERSION=${var.box_version}"]
    scripts          = ["${path.root}/../scripts/base.sh"]
  }

  # --- virtualbox: the image is already configured; add guest support ----
  provisioner "shell" {
    only   = ["virtualbox-ovf.virtualbox"]
    inline = ["mkdir -p /tmp/hako"]
  }

  provisioner "file" {
    only        = ["virtualbox-ovf.virtualbox"]
    sources     = ["${path.root}/../files/virtualbox/vboxguest-rcu-unlock.patch"]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    only            = ["virtualbox-ovf.virtualbox"]
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts         = ["${path.root}/../scripts/guest-additions.sh"]
  }

  # --- every provider -----------------------------------------------------
  provisioner "shell" {
    execute_command  = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    environment_vars = ["HAKO_PROVIDER=${source.name}"]
    scripts          = ["${path.root}/../scripts/cleanup.sh"]
  }

  post-processor "vagrant" {
    output               = "${local.box_dir}/${local.box_name}-${var.box_version}-{{ .Provider }}-${var.arch}.box"
    vagrantfile_template = "${path.root}/../vagrantfiles/box.rb"
    compression_level    = 6
    keep_input_artifact  = true
  }
}
