$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Import-Module C:\Windows\Temp\AdcsLab.Seeds.psm1 -Force

Write-LabLog 'seeding ESC1'
Seed-Esc01 -Domain 'corp.test' -DcIp '10.213.1.10' -CaName 'CORP-CA'
