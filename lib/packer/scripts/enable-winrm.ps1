# Enable WinRM for Vagrant over HTTP/Basic (lab network only).
# Idempotent: safe to run from Autounattend, provisioners, and the base box.

$ErrorActionPreference = 'Stop'

# Make the NIC's profile private so WinRM firewall rules apply predictably.
try {
    Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private
}
catch {
    Write-Warning "Could not set the network profile to Private: $($_.Exception.Message)"
}

Enable-PSRemoting -Force -SkipNetworkProfileCheck

cmd.exe /c winrm quickconfig -q
cmd.exe /c winrm set winrm/config '@{MaxTimeoutms="1800000"}'
cmd.exe /c winrm set winrm/config/winrs '@{MaxMemoryPerShellMB="1024"}'
cmd.exe /c winrm set winrm/config/service '@{AllowUnencrypted="true"}'
cmd.exe /c winrm set winrm/config/service/auth '@{Basic="true"}'
cmd.exe /c winrm set winrm/config/client/auth '@{Basic="true"}'
cmd.exe /c winrm set winrm/config/listener?Address=*+Transport=HTTP '@{Port="5985"}'

Set-Service -Name WinRM -StartupType Automatic
Restart-Service -Name WinRM -Force

# The group name differs slightly by SKU/language; make both attempts and
# ignore the one that does not exist.
cmd.exe /c netsh advfirewall firewall set rule group="Windows Remote Administration" new enable=yes
cmd.exe /c netsh advfirewall firewall set rule name="Windows Remote Management (HTTP-In)" new enable=yes action=allow profile=any

Write-Host 'WinRM is enabled on port 5985 (HTTP, Basic, AllowUnencrypted).'

# The Autounattend first-logon command and the Packer provisioner may both run
# this. WinRM being already configured is success, not a failure.
exit 0
