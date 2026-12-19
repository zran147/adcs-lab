# Legacy/manual seed path. `lab.ps1 up` seeds ESC1 from DC01 in
# provision/15-ca-complete.ps1.
$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

$inner = 'C:\Windows\Temp\20-vuln-inner.ps1'
@'
$ErrorActionPreference = 'Stop'
$status = 'C:\Windows\Temp\20-vuln.status'
Start-Transcript -Path 'C:\Windows\Temp\20-vuln.log' -Force | Out-Null
try {
    Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
    Import-Module C:\Windows\Temp\AdcsLab.Seeds.psm1 -Force

    Write-LabLog 'seeding ESC1'
    Seed-Esc01 -Domain 'corp.test' -DcIp '10.213.1.10' -CaName 'CORP-CA'

    'OK' | Set-Content -LiteralPath $status -Encoding ASCII
}
catch {
    ('FAIL: ' + $_.Exception.Message) | Set-Content -LiteralPath $status -Encoding ASCII
    throw
}
finally {
    Stop-Transcript -ErrorAction SilentlyContinue | Out-Null
}
'@ | Set-Content -LiteralPath $inner -Encoding UTF8

Invoke-LabAsDomainAdmin -Name '20-vuln' -ScriptPath $inner
