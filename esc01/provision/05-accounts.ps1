$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

Wait-LabHealthy -Domain 'corp.test' -DcIp '10.213.1.10'

Write-LabLog 'creating lab principals'

New-LabUser -Name 'adcsadmin' -Password 'Passw0rd!' -Domain 'corp.test' -Groups @('Domain Admins', 'Enterprise Admins')
New-LabUser -Name 'attacker'  -Password 'Passw0rd!' -Domain 'corp.test'
New-LabUser -Name 'victim'    -Password 'Passw0rd!' -Domain 'corp.test'

# The root CA is workgroup-joined; give it a DNS record so CA01 can reach it.
Add-DnsServerResourceRecordA -Name 'root01' -ZoneName 'corp.test' -IPv4Address '10.213.1.12' -ErrorAction SilentlyContinue
Add-DnsServerResourceRecordA -Name 'ca01'   -ZoneName 'corp.test' -IPv4Address '10.213.1.11' -ErrorAction SilentlyContinue
Add-DnsServerResourceRecordA -Name 'ws01'   -ZoneName 'corp.test' -IPv4Address '10.213.1.20' -ErrorAction SilentlyContinue

Write-LabLog 'accounts ready'
