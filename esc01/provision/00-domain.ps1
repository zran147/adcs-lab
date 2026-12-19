$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

# The lab is host-only. The firewall must not block LDAP/Kerberos/SMB/WinRM
# from member VMs; a default DC profile blocks the WS/CA join.
Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled False -ErrorAction SilentlyContinue

# Pin lab hostnames and stop the NAT adapter from registering 10.0.2.15 in DNS.
$hostsFile = 'C:\Windows\System32\drivers\etc\hosts'
foreach ($entry in @(
    '10.213.1.10 dc01.corp.test',
    '10.213.1.11 ca01.corp.test',
    '10.213.1.12 root01.corp.test'
)) {
    $name = ($entry -split '\s+')[1]
    if (-not (Select-String -Path $hostsFile -Pattern ([regex]::Escape($name)) -Quiet)) {
        Add-Content -Path $hostsFile -Value $entry
    }
}
Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -like '10.0.2.*' } |
    ForEach-Object {
        Get-DnsClient -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue |
            Set-DnsClient -RegisterThisConnectionsAddress $false -ErrorAction SilentlyContinue
    }
ipconfig /flushdns | Out-Null

if ((Get-WmiObject Win32_ComputerSystem).PartOfDomain) {
    Write-LabLog 'already domain-joined; skipping promotion'
    return
}

Write-LabLog 'installing AD DS management tools'
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
Import-Module ADDSDeployment -ErrorAction Stop

$safeMode = ConvertTo-SecureString 'Passw0rd!' -AsPlainText -Force
Write-LabLog 'promoting DC01 to a new forest (corp.test)'

Install-ADDSForest `
    -DomainName corp.test `
    -DomainNetbiosName CORP `
    -InstallDns `
    -SafeModeAdministratorPassword $safeMode `
    -NoRebootOnCompletion `
    -Force
