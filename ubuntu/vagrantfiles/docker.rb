# Vagrantfile embedded in hako/ubuntu-26.04-docker (merged under the user's
# own Vagrantfile, which wins on any conflicting setting).
Vagrant.configure("2") do |config|
  config.vm.box_check_update = true

  config.vm.provider "vz" do |vz|
    # Run amd64 containers with Rosetta. Only Apple Silicon Macs have it.
    vz.rosetta = true if `uname -m`.strip == "arm64"
  end
end
