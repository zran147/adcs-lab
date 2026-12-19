$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

# Host-only lab: allow AD join, CA RPC, and verification from other VMs.
Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled False -ErrorAction SilentlyContinue

# The DC also registers its NAT address; pin lab hostnames to the host-only
# network so DC locator and CA RPC do not pick 10.0.2.15.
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
ipconfig /flushdns | Out-Null

if ((Get-WmiObject Win32_ComputerSystem).PartOfDomain) {
    Write-LabLog 'already domain-joined; skipping join'
    return
}

Write-LabLog 'pointing the lab NIC at DC01 for DNS'
$labIp = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -like '10.213.1.*' } |
    Select-Object -First 1
if (-not $labIp) {
    throw 'Could not find the lab NIC (10.213.1.0/24).'
}

Set-DnsClientServerAddress -InterfaceIndex $labIp.InterfaceIndex -ServerAddresses '10.213.1.10'
Set-NetIPInterface -InterfaceIndex $labIp.InterfaceIndex -InterfaceMetric 1
Wait-LabHealthy -Domain 'corp.test' -DcIp '10.213.1.10'

# LDAP can be up before SMB/RPC and the DC locator are ready; Add-Computer then
# fails with "network path was not found" on a fresh DC.
foreach ($port in @(445, 135)) {
    $deadline = (Get-Date).AddMinutes(5)
    while ((Get-Date) -lt $deadline) {
        if (Test-NetConnection -ComputerName '10.213.1.10' -Port $port -InformationLevel Quiet -WarningAction SilentlyContinue) { break }
        Start-Sleep -Seconds 5
    }
}
$deadline = (Get-Date).AddMinutes(5)
while ((Get-Date) -lt $deadline) {
    & nltest.exe /dsgetdc:corp.test 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { break }
    Start-Sleep -Seconds 5
}

Write-LabLog 'joining corp.test'
$secure = ConvertTo-SecureString 'Passw0rd!' -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('CORP\adcsadmin', $secure)

for ($attempt = 1; $attempt -le 4; $attempt++) {
    try {
        Add-Computer -DomainName 'corp.test' -Credential $cred -Force -Restart:$false -ErrorAction Stop
        break
    }
    catch {
        if ($attempt -eq 4) { throw }
        Write-LabLog "join attempt $attempt failed; retrying in 15s"
        Start-Sleep -Seconds 15
    }
}
Write-LabLog 'join complete; reload follows'
