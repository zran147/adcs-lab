# Legacy/manual CA path. `lab.ps1 up` uses provision/15-ca-complete.ps1 from
# DC01 instead, because the pending request and AD publish need a domain token.
$ErrorActionPreference = 'Stop'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force

# CA installation and template edits need a domain identity. The WinRM session
# is the local Administrator on the member server, so run the privileged part as
# CORP\adcsadmin through a scheduled task.
Write-LabLog 'installing AD PowerShell tools for template edits'
Install-WindowsFeature RSAT-AD-PowerShell | Out-Null

$inner = 'C:\Windows\Temp\10-ca-inner.ps1'
@'
$ErrorActionPreference = 'Stop'
$status = 'C:\Windows\Temp\10-ca.status'
Start-Transcript -Path 'C:\Windows\Temp\10-ca.log' -Force | Out-Null
try {
    Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
    Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force

    Write-LabLog 'installing the enterprise subordinate CA'
    Install-LabEnterpriseCa `
        -CommonName 'CORP-CA' `
        -ParentCa 'root01.corp.test\CORP-ROOT' `
        -RootUser 'CORP\adcsadmin' `
        -RootPassword 'Passw0rd!' `
        -ValidityYears 10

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

Invoke-LabAsDomainAdmin -Name '10-ca' -ScriptPath $inner
