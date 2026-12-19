$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force

# The standalone root installs while workgroup. `lab.ps1 up` then joins it to
# the domain so DC01/CA01 can manage it over WinRM. It remains a standalone CA
# and is halted after setup. This also lets CA01 read the root certificate/CRL
# and submit the subordinate request with a domain credential.
New-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' `
    -Name 'LocalAccountTokenFilterPolicy' -Value 1 -PropertyType DWord -Force | Out-Null
Get-NetConnectionProfile -ErrorAction SilentlyContinue |
    Set-NetConnectionProfile -NetworkCategory Private -ErrorAction SilentlyContinue
# Lab-only isolated root: disable the host firewall so CA01's DCOM/RPC parent
# request and SMB copy are not blocked by missing/misnamed rule groups.
Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled False -ErrorAction SilentlyContinue
foreach ($group in @('File and Printer Sharing', 'Remote Administration', 'Windows Management Instrumentation (WMI)')) {
    Enable-NetFirewallRule -DisplayGroup $group -ErrorAction SilentlyContinue
}

Write-LabLog 'installing the offline root CA'
Install-LabRootCa -CommonName 'CORP-ROOT' -ValidityYears 20
