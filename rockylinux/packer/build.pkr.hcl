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
      "${path.root}/../files/99-hako.cfg",
      "${path.root}/../files/ds-identify.cfg",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    only             = ["qemu.libvirt"]
    execute_command  = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    environment_vars = ["HAKO_IMAGE=${var.cloud_image_url}", "HAKO_VERSION=${var.box_version}", "HAKO_BOX=hako/${local.box_name}"]
    scripts          = ["${path.root}/../scripts/base.sh"]
  }

  # Boot the upgraded kernel so the old one can be removed. The reboot is
  # scheduled a few seconds out and Packer pauses past it. AccuracySec is set
  # because a systemd timer may otherwise fire up to a minute late, after the
  # pause, and Packer runs the next script on the old boot over its still-open
  # connection. sshd stops right away so no new connection reaches that boot.
  provisioner "shell" {
    only              = ["qemu.libvirt"]
    inline            = ["sudo systemd-run --on-active=3 --timer-property=AccuracySec=1s systemctl reboot", "sudo systemctl stop sshd.service"]
    expect_disconnect = true
    pause_after       = "45s"
  }

  provisioner "shell" {
    only            = ["qemu.libvirt"]
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts         = ["${path.root}/../scripts/kernel.sh"]
  }

  # --- virtualbox: the image is already configured; add Guest Additions --
  # guest-facts.sh prints the kernel and firmware for scripts/run-log first,
  # so a failed Guest Additions build still records what it was built for.
  provisioner "shell" {
    only            = ["virtualbox-ovf.virtualbox"]
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts = [
      "${path.root}/../scripts/guest-facts.sh",
      "${path.root}/../scripts/guest-additions.sh",
    ]
  }

  # --- every provider -----------------------------------------------------
  provisioner "shell" {
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts = [
      "${path.root}/../scripts/guest-facts.sh",
      "${path.root}/../scripts/cleanup.sh",
    ]
  }

  post-processor "vagrant" {
    output               = "${local.box_dir}/${local.box_name}-${var.box_version}-{{ .Provider }}-${var.arch}.box"
    vagrantfile_template = "${path.root}/../vagrantfiles/box.rb"
    compression_level    = 6
    keep_input_artifact  = true
  }
}
