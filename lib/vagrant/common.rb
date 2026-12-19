# Shared Vagrant helpers for the ADCS labs.
#
# Providers:
#   libvirt    Linux/WSL2 (primary on Linux)
#   virtualbox Windows host (primary on Windows)
#
# Hyper-V is intentionally not implemented: Vagrant's Hyper-V provider ignores
# Vagrantfile networking and cannot set static IPs. See docs/windows-host.md.

module AdcsLab
  PROVIDER = ENV.fetch("ADCS_PROVIDER") { Gem.win_platform? ? "virtualbox" : "libvirt" }
  BOX = ENV.fetch("ADCS_BOX", "adcs-lab/windows-2022-baseline")
  BOX_VERSION = ENV["ADCS_BOX_VERSION"]
  WINRM_USER = ENV.fetch("ADCS_WINRM_USER", "Administrator")
  WINRM_PASSWORD = ENV.fetch("ADCS_WINRM_PASSWORD", "Passw0rd!")

  def self.lab_id
    File.basename(Dir.pwd)
  end

  # Define one Windows VM.
  #
  # steps is a list of either a provisioner script path (relative to the
  # Vagrantfile) or :reload. A reload is needed after domain promotion/join.
  def self.vm(config, name:, hostname:, ip:, memory:, cpus:, steps:)
    config.vm.define name do |vm|
      vm.vm.box = BOX
      vm.vm.box_version = BOX_VERSION if BOX_VERSION
      vm.vm.hostname = hostname
      vm.vm.guest = :windows
      vm.vm.boot_timeout = 1800
      vm.vm.communicator = "winrm"

      vm.winrm.username = WINRM_USER
      vm.winrm.password = WINRM_PASSWORD
      vm.winrm.timeout = 1800
      vm.winrm.retry_limit = 30
      vm.winrm.retry_delay = 10

      # Static lab address. libvirt uses its management network; VirtualBox
      # creates a host-only network on the host.
      vm.vm.network :private_network, ip: ip

      # Do not use a synced folder for source; the boxes are disposable.
      vm.vm.synced_folder ".", "/vagrant", disabled: true

      case PROVIDER
      when "libvirt"
        vm.vm.provider :libvirt do |lv|
          lv.memory = memory
          lv.cpus = cpus
          lv.disk_bus = "virtio"
          lv.nic_model_type = "virtio"
        end
      when "virtualbox"
        vm.vm.provider :virtualbox do |vb|
          vb.name = "adcs-#{lab_id}-#{name}"
          vb.memory = memory
          vb.cpus = cpus
          # The lab adapter is NIC 2 (NIC 1 is Vagrant's NAT). Capture can be
          # enabled with:
          #   vb.customize ["modifyvm", :id, "--nictrace2", "on",
          #                 "--nictracefile2", "capture/wire/#{name}.pcap"]
        end
      else
        raise "Unsupported ADCS_PROVIDER=#{PROVIDER.inspect}; use libvirt or virtualbox"
      end

      # Shared PowerShell modules. Keep these in sync with lib/ps/.
      %w[
        AdcsLab.Common.psm1
        AdcsLab.Pki.psm1
        AdcsLab.Seeds.psm1
      ].each do |mod|
        vm.vm.provision "file",
          source: "../lib/ps/#{mod}",
          destination: "C:/Windows/Temp/#{mod}"
      end

      # Step execution is driven by the host wrappers (`lab.ps1` / `lab`)
      # through `vagrant winrm`. Vagrant's shell provisioner intermittently
      # failed to start PowerShell on fresh Windows boxes, and the built-in
      # `powershell` provisioner is not available in this Vagrant build.
      # `steps` remains in the signature so existing Vagrantfiles keep working.
      steps
    end
  end
end
