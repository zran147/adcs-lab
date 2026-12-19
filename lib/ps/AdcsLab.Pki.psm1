# Two-tier PKI helpers for ADCS labs.
# The CA names and URLs are fixed by ADR-0018; per-lab variation belongs in seeds.

Set-StrictMode -Version Latest

function Invoke-CertUtil {
    param([Parameter(Mandatory)][string[]] $Arguments)
    & certutil.exe @Arguments | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "certutil failed ($LASTEXITCODE): certutil $($Arguments -join ' ')"
    }
}

function Install-LabIisPki {
    [CmdletBinding()]
    param()

    Write-LabLog 'installing IIS for the PKI web endpoint'
    Install-WindowsFeature Web-Server -IncludeManagementTools | Out-Null
    New-Item -ItemType Directory -Force C:\inetpub\wwwroot\pki | Out-Null

    Import-Module WebAdministration
    foreach ($mime in @(
        @{ Extension = '.crl'; MimeType = 'application/pkix-crl' },
        @{ Extension = '.crt'; MimeType = 'application/x-x509-ca-cert' }
    )) {
        try {
            Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
                -Name '.' -Value @{ fileExtension = $mime.Extension; mimeType = $mime.MimeType } -ErrorAction Stop
        }
        catch {
            # IIS rejects a duplicate mimeMap entry; that is fine on re-runs.
            if ($_.Exception.Message -notmatch 'duplicate') { throw }
        }
    }
}

function Set-LabCaPublication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $CaName,
        [string] $WebBase = 'http://ca01.corp.test/pki/'
    )

    Write-LabLog "configuring AIA/CDP for $CaName"
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLPeriodUnits', '10')
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLPeriod', 'Years')
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLDeltaPeriodUnits', '0')
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLDeltaPeriod', 'Days')
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLOverlapPeriodUnits', '12')
    Invoke-CertUtil -Arguments @('-setreg', 'CA\CRLOverlapPeriod', 'Hours')

    Invoke-CertUtil -Arguments @(
        '-setreg', 'CA\CRLPublicationURLs',
        "1:$env:SystemRoot\System32\CertSrv\CertEnroll\%3%8%9.crl\n2:${WebBase}%3%8%9.crl"
    )
    Invoke-CertUtil -Arguments @(
        '-setreg', 'CA\CACertPublicationURLs',
        "1:$env:SystemRoot\System32\CertSrv\CertEnroll\%1_%3%4.crt\n2:${WebBase}%1_%3%4.crt"
    )

    if (Get-Service CertSvc -ErrorAction SilentlyContinue) {
        Start-Service CertSvc -ErrorAction SilentlyContinue
        Restart-Service CertSvc -Force -ErrorAction SilentlyContinue
    }

    $pinged = $false
    for ($i = 0; $i -lt 12; $i++) {
        & certutil.exe -ping 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $pinged = $true; break }
        Start-Sleep -Seconds 5
    }
    if (-not $pinged) { throw "CertSvc did not respond after restart ($CaName)" }

    $crlUpdated = $false
    for ($i = 0; $i -lt 6; $i++) {
        try {
            Invoke-CertUtil -Arguments @('-crl')
            $crlUpdated = $true
            break
        }
        catch {
            Start-Sleep -Seconds 5
        }
    }
    if (-not $crlUpdated) { throw "certutil -crl failed for $CaName after restart" }
}

function Copy-LabRootArtifacts {
    [CmdletBinding()]
    param(
        [string] $RootHost = 'root01.corp.test',
        [string] $RootUser = 'CORP\adcsadmin',
        [string] $RootPassword = 'Passw0rd!'
    )

    Write-LabLog "copying root certificate/CRL from $RootHost"
    $secure = ConvertTo-SecureString $RootPassword -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential($RootUser, $secure)
    New-PSDrive -Name adcsroot -PSProvider FileSystem -Root "\\$RootHost\c$" -Credential $cred -Scope Script | Out-Null
    try {
        $src = 'adcsroot:\Windows\System32\CertSrv\CertEnroll'
        Copy-Item "$src\*.crt", "$src\*.crl" C:\inetpub\wwwroot\pki\ -Force
    }
    finally {
        Remove-PSDrive -Name adcsroot -Force -ErrorAction SilentlyContinue
    }

    # The CA service checks revocation of its own certificate at startup. Trust
    # the root and stage its CRL locally so a standalone/offline root does not
    # leave CertSvc stopped with CRYPT_E_REVOCATION_OFFLINE.
    Get-ChildItem C:\inetpub\wwwroot\pki\*.crt -ErrorAction SilentlyContinue | ForEach-Object {
        & certutil.exe -addstore -f Root $_.FullName | Out-Null
    }
    Get-ChildItem C:\inetpub\wwwroot\pki\*.crl -ErrorAction SilentlyContinue | ForEach-Object {
        New-Item -ItemType Directory -Force C:\Windows\System32\CertSrv\CertEnroll | Out-Null
        Copy-Item $_.FullName C:\Windows\System32\CertSrv\CertEnroll\ -Force -ErrorAction SilentlyContinue
    }
}

function Install-LabRootCa {
    [CmdletBinding()]
    param(
        [string] $CommonName = 'CORP-ROOT',
        [int] $ValidityYears = 20
    )

    Write-LabLog "installing standalone root CA $CommonName"

    $svc = Get-Service CertSvc -ErrorAction SilentlyContinue
    if ($svc) {
        Write-LabLog 'CertSvc already present; refreshing AIA/CDP and skipping reinstall'
        if ($svc.Status -ne 'Running') { Start-Service CertSvc -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3 }
        Set-LabCaPublication -CaName $CommonName
        return
    }

    Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null

    $params = @{
        CAType              = 'StandaloneRootCA'
        CACommonName        = $CommonName
        CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
        KeyLength           = 4096
        HashAlgorithmName   = 'SHA256'
        ValidityPeriod      = 'Years'
        ValidityPeriodUnits = $ValidityYears
        Force               = $true
    }
    try {
        Install-AdcsCertificationAuthority @params | Out-Null
    }
    catch {
        # A stopped/just-booted root can miss the Get-Service check above even
        # though the CA is already configured. Treat that as idempotent.
        if ($_.Exception.Message -notmatch 'already installed') { throw }
        Write-LabLog 'root CA is already installed; refreshing publication'
    }

    if ((Get-Service CertSvc -ErrorAction SilentlyContinue).Status -ne 'Running') {
        Start-Service CertSvc -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 3
    }
    Set-LabCaPublication -CaName $CommonName
    Write-LabLog 'root CA installed; copy its certificate/CRL to CA01 IIS'
}

function Install-LabEnterpriseCa {
    [CmdletBinding()]
    param(
        [string] $CommonName = 'CORP-CA',
        [string] $ParentCa = 'root01.corp.test\CORP-ROOT',
        [string] $RootHost = 'root01.corp.test',
        [string] $RootUser = 'CORP\adcsadmin',
        [string] $RootPassword = 'Passw0rd!',
        [int] $ValidityYears = 10
    )

    Write-LabLog "installing enterprise subordinate CA $CommonName"

    $configured = $false
    & certutil.exe -ping 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { $configured = $true }
    if ($configured) {
        Write-LabLog 'CA already configured; skipping enterprise CA reinstall'
        return
    }

    Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null

    # Publish the root before the CA starts: CertSvc checks revocation of its
    # own certificate at startup and will not start if the root CRL is offline.
    Install-LabIisPki
    Copy-LabRootArtifacts -RootHost $RootHost -RootUser $RootUser -RootPassword $RootPassword

    $secure = ConvertTo-SecureString $RootPassword -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential($RootUser, $secure)

    # A subordinate CA's validity is fixed by the parent. Passing
    # ValidityPeriod/ValidityPeriodUnits here makes CA setup fail at set_CAType
    # with 0x80071709 because the subordinate CA type forbids those properties.
    $params = @{
        CAType              = 'EnterpriseSubordinateCA'
        CACommonName        = $CommonName
        ParentCA            = $ParentCa
        Credential          = $cred
        CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
        KeyLength           = 4096
        HashAlgorithmName   = 'SHA256'
        Force               = $true
    }
    Install-AdcsCertificationAuthority @params | Out-Null

    & certutil.exe -ping 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        $req = Get-ChildItem -Path 'C:\' -Filter "*_$CommonName.req" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $where = if ($req) { $req.FullName } else { 'the CA request file under C:\' }
        throw "Subordinate CA '$CommonName' is pending. Issue $where on $ParentCa, install the certificate, then start CertSvc. See docs/pki-provisioning.md section 3."
    }

    Set-LabCaPublication -CaName $CommonName

    $src = "$env:SystemRoot\System32\CertSrv\CertEnroll"
    Copy-Item "$src\*.crt", "$src\*.crl" C:\inetpub\wwwroot\pki\ -Force
    Write-LabLog 'enterprise CA installed; root artifacts must already be in C:\inetpub\wwwroot\pki'
}

Export-ModuleMember -Function *
