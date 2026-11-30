$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

Write-LabLog 'joining corp.test'
$secure = ConvertTo-SecureString 'Passw0rd!' -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('CORP\adcsadmin', $secure)

Add-Computer -DomainName 'corp.test' -Credential $cred -Force -Restart:$false
Write-LabLog 'join complete; reload follows'
