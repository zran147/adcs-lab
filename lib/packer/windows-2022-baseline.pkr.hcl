# Windows Server 2022 baseline box for the ADCS labs (VirtualBox).
#
# Build (Windows host):
#   .\build.ps1 -IsoPath C:\isos\SERVER_EVAL_x64FRE_en-us.iso
#
# Or with the default Microsoft evaluation URL and an explicit checksum:
#   .\build.ps1 -IsoChecksum sha256:<hex>
#
# The same source builds the ESC15-only legacy box by passing an older ISO and
# -Esc15 to build.ps1. Never commit ISOs or .box files.

packer {
  required_version = ">= 1.11.0"

  required_plugins {
    virtualbox = {
      source  = "github.com/hashicorp/virtualbox"
      version = ">= 1.1.0"
    }
    vagrant = {
      source  = "github.com/hashicorp/vagrant"
      version = ">= 1.1.0"
    }
  }
}

variable "iso_url" {
  type        = string
  description = "Windows Server 2022 Evaluation ISO (URL or local path)."
  default     = "https://software-static.download.prss.microsoft.com/sg/download/888969d5-f34g-4e03-ac9d-1f9786c66749/SERVER_EVAL_x64FRE_en-us.iso"
}

variable "iso_checksum" {
  type        = string
  description = "sha256:<hex> of the ISO. Required; verify it yourself."
}

variable "vm_name" {
  type    = string
  default = "adcs-lab-windows-2022-baseline"
}

variable "box_output" {
  type    = string
  default = "out/windows-2022-baseline.box"
}

variable "memory" {
  type    = string
  default = "4096"
}

variable "cpus" {
  type    = string
  default = "2"
}

variable "disk_size" {
  type    = string
  default = "61440"
}

variable "headless" {
  type    = string
  default = "true"
}

variable "boot_wait" {
  type    = string
  default = "2m"
}

variable "shutdown_timeout" {
  type    = string
  default = "30m"
}

variable "winrm_username" {
  type    = string
  default = "Administrator"
}

variable "winrm_password" {
  type    = string
  default = "Passw0rd!"
}

variable "install_wireshark" {
  type    = string
  default = "true"
}

variable "install_updates" {
  type        = string
  description = "Install Windows updates before baseline hardening; false for the ESC15 legacy box."
  default     = "true"
}

variable "install_lcu" {
  type        = string
  description = "Install the offline cumulative update MSU; false for the ESC15 legacy box."
  default     = "true"
}

variable "lcu_path" {
  type        = string
  description = "Local path to the offline cumulative update MSU."
  default     = "../../isos/windows10.0-kb5131090-x64.msu"
}

variable "wireshark_url" {
  type    = string
  default = "https://2.na.dl.wireshark.org/win64/Wireshark-4.6.10-x64.msi"
}

variable "wireshark_sha256" {
  type        = string
  description = "Optional SHA-256 of the Wireshark MSI; recommended."
  default     = ""
}

source "virtualbox-iso" "baseline" {
  vm_name          = var.vm_name
  guest_os_type    = "Windows2022_64"
  output_directory = "out/packer-${var.vm_name}"

  iso_url      = var.iso_url
  iso_checksum = var.iso_checksum

  cpus      = var.cpus
  memory    = var.memory
  disk_size = var.disk_size

  headless = var.headless
  boot_wait = var.boot_wait

  # Autounattend.xml performs the install; enable-winrm.ps1 is called from its
  # FirstLogonCommands. sysprep.bat is the shutdown command and also copies the
  # OOBE answer file used after /generalize.
  floppy_files = [
    "answer_files/Autounattend.xml",
    "answer_files/unattend-oobe.xml",
    "scripts/enable-winrm.ps1",
    "scripts/sysprep.bat"
  ]

  communicator   = "winrm"
  winrm_username = var.winrm_username
  winrm_password = var.winrm_password
  winrm_timeout  = "2h"

  # Attach the Guest Additions ISO that ships with the installed VirtualBox.
  # scripts/install-guest-additions.ps1 finds and installs it.
  guest_additions_mode = "attach"

  shutdown_command = "A:\\sysprep.bat"
  shutdown_timeout = var.shutdown_timeout

  # Keep the build deterministic and quiet.
  vboxmanage = [
    ["modifyvm", "{{.Name}}", "--audio", "none"],
    ["modifyvm", "{{.Name}}", "--vram", "128"],
    ["modifyvm", "{{.Name}}", "--graphicscontroller", "vboxsvga"],
    ["sharedfolder", "add", "{{.Name}}", "--name", "isos", "--hostpath", "C:\\Users\\zahra\\adcs-lab\\isos", "--automount"]
  ]
}

build {
  sources = ["source.virtualbox-iso.baseline"]

  # Autounattend already enabled WinRM on first logon (Packer is connected), so
  # do not re-run enable-winrm.ps1 here. Clear any pending reboot from Setup
  # before installing Guest Additions.
  provisioner "windows-restart" {
    restart_timeout = "10m"
  }

  provisioner "powershell" {
    script = "scripts/install-guest-additions.ps1"
  }

  provisioner "windows-restart" {
    restart_timeout = "10m"
  }

  # Patch the box before baseline.ps1 disables Windows Update. Two passes with
  # restarts cover the cumulative update and follow-up servicing/.NET updates.
  provisioner "powershell" {
    script          = "scripts/update-windows.ps1"
    timeout         = "2h"
    environment_vars = ["INSTALL_UPDATES=${var.install_updates}"]
  }

  provisioner "windows-restart" {
    restart_timeout = "20m"
  }

  provisioner "powershell" {
    script          = "scripts/update-windows.ps1"
    timeout         = "2h"
    environment_vars = ["INSTALL_UPDATES=${var.install_updates}"]
  }

  provisioner "windows-restart" {
    restart_timeout = "20m"
  }

  # Windows Update's service hangs on this evaluation image, so inject the
  # cumulative update as an offline MSU. `-SkipUpdates` disables the online
  # passes; the MSU is read from the VirtualBox shared folder `isos`.
  # Install the SSU first, reboot, then install the LCU.
  provisioner "powershell" {
    script           = "scripts/install-ssu.ps1"
    timeout          = "1h"
    environment_vars = ["INSTALL_LCU=${var.install_lcu}"]
  }

  provisioner "windows-restart" {
    restart_timeout = "20m"
  }

  provisioner "powershell" {
    script           = "scripts/install-lcu.ps1"
    timeout          = "3h"
    environment_vars = ["INSTALL_LCU=${var.install_lcu}"]
  }

  provisioner "windows-restart" {
    restart_timeout = "20m"
  }

  provisioner "powershell" {
    script = "scripts/baseline.ps1"
  }

  provisioner "powershell" {
    script = "scripts/install-wireshark.ps1"

    environment_vars = [
      "WIRESHARK_URL=${var.wireshark_url}",
      "WIRESHARK_SHA256=${var.wireshark_sha256}",
      "INSTALL_WIRESHARK=${var.install_wireshark}"
    ]
  }

  # Wireshark/Guest Additions can leave a pending reboot; clear it before
  # sysprep so /generalize does not refuse to run.
  provisioner "windows-restart" {
    restart_timeout = "10m"
  }

  provisioner "powershell" {
    script = "scripts/cleanup.ps1"
  }

  post-processor "vagrant" {
    output               = var.box_output
    vagrantfile_template  = "vagrantfile.template"
    keep_input_artifact   = false
  }
}
