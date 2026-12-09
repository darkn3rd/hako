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
      "${path.root}/../files/hako-ssh-hostkeys.service",
      "${path.root}/../files/hako-pacman-init.service",
    ]
    destination = "/tmp/hako/"
  }

  provisioner "shell" {
    only            = ["qemu.libvirt"]
    execute_command = "{{ .Vars }} sudo -E bash -euo pipefail '{{ .Path }}'"
    scripts         = ["${path.root}/../scripts/base.sh"]
  }

  # Boot the upgraded kernel: Arch replaces the kernel in place (no old
  # kernels to purge), but until a reboot the running kernel has no modules
  # on disk. The reboot also proves the upgraded image still boots.
  provisioner "shell" {
    only              = ["qemu.libvirt"]
    inline            = ["sudo systemd-run --on-active=3 systemctl reboot"]
    expect_disconnect = true
    pause_after       = "45s"
  }

  provisioner "shell" {
    only   = ["qemu.libvirt"]
    inline = ["test -d /usr/lib/modules/$(uname -r) && echo \"running kernel $(uname -r): ok\""]
  }

  # --- virtualbox: the image is already configured; add guest utilities --
  # guest-facts.sh prints the kernel and firmware for scripts/run-log first,
  # so a failed guest utilities install still records what it was built for.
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
