$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

$safeMode = ConvertTo-SecureString 'Passw0rd!' -AsPlainText -Force
Write-LabLog 'promoting DC01 to a new forest (corp.test)'

Install-ADDSForest `
    -DomainName corp.test `
    -DomainNetbiosName CORP `
    -InstallDns `
    -SafeModeAdministratorPassword $safeMode `
    -NoRebootOnCompletion `
    -Force
