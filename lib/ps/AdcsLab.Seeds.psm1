# Per-ESC seed functions. One function per lab, called from provision/20-vuln.ps1.

Set-StrictMode -Version Latest

$script:Common = Join-Path $PSScriptRoot 'AdcsLab.Common.psm1'
Import-Module $script:Common -Force

function Seed-Esc01 {
    [CmdletBinding()]
    param(
        [string] $Domain = 'corp.test',
        [string] $DcIp = '10.213.1.10',
        [string] $CaName = 'CORP-CA',
        [switch] $Mitigated
    )

    Wait-LabHealthy -Domain $Domain -DcIp $DcIp
    Set-LabDcServer -Server $DcIp

    # The built-in User template is a V1 template and is already published.
    # This first scaffold edits it in place; a later revision can clone it as
    # ESC1-Vuln once New-LabTemplate exists.
    $nameFlag = 1
    if ($Mitigated) { $nameFlag = 0 }

    Set-LabTemplate -Name 'User' -Properties @{
        'msPKI-Certificate-Name-Flag' = $nameFlag
        'msPKI-Enrollment-Flag'       = 0
        'msPKI-RA-Signature'          = 0
        'pKIExtendedKeyUsage'         = @(
            '1.3.6.1.5.5.7.3.2',       # Client Authentication
            '1.3.6.1.4.1.311.20.2.2'   # Smart Card Logon
        )
    }

    Publish-LabTemplate -Name 'User'

    $variant = 'vulnerable'
    if ($Mitigated) { $variant = 'mitigated' }

    Write-LabSeedMarker -Esc 1 -Variant $variant -Details @{
        template   = 'User'
        nameFlag   = $nameFlag
        ca         = $CaName
        enrollment = 'Domain Users (default)'
    }
}

Export-ModuleMember -Function Seed-Esc01
