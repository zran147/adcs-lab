$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force

Write-LabLog 'installing the enterprise subordinate CA'
Install-LabEnterpriseCa `
    -CommonName 'CORP-CA' `
    -ParentCa 'root01.corp.test\CORP-ROOT' `
    -RootUser 'root01\Administrator' `
    -RootPassword 'Passw0rd!' `
    -ValidityYears 10
