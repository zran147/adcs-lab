$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force

Write-LabLog 'installing the offline root CA'
Install-LabRootCa -CommonName 'CORP-ROOT' -ValidityYears 20
