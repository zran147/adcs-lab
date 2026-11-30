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
    Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
        -Name '.' -Value @{ fileExtension = '.crl'; mimeType = 'application/pkix-crl' } -ErrorAction SilentlyContinue
    Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
        -Name '.' -Value @{ fileExtension = '.crt'; mimeType = 'application/x-x509-ca-cert' } -ErrorAction SilentlyContinue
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

    Restart-Service CertSvc -Force
    Invoke-CertUtil -Arguments @('-crl')
}

function Copy-LabRootArtifacts {
    [CmdletBinding()]
    param(
        [string] $RootHost = 'root01.corp.test',
        [string] $RootUser = 'root01\Administrator',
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
}

function Install-LabRootCa {
    [CmdletBinding()]
    param(
        [string] $CommonName = 'CORP-ROOT',
        [int] $ValidityYears = 20
    )

    Write-LabLog "installing standalone root CA $CommonName"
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
    Install-AdcsCertificationAuthority @params | Out-Null

    Set-LabCaPublication -CaName $CommonName
    Write-LabLog 'root CA installed; copy its certificate/CRL to CA01 IIS'
}

function Install-LabEnterpriseCa {
    [CmdletBinding()]
    param(
        [string] $CommonName = 'CORP-CA',
        [string] $ParentCa = 'root01.corp.test\CORP-ROOT',
        [string] $RootUser = 'root01\Administrator',
        [string] $RootPassword = 'Passw0rd!',
        [int] $ValidityYears = 10
    )

    Write-LabLog "installing enterprise subordinate CA $CommonName"
    Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null

    $secure = ConvertTo-SecureString $RootPassword -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential($RootUser, $secure)

    $params = @{
        CAType              = 'EnterpriseSubordinateCA'
        CACommonName        = $CommonName
        ParentCA            = $ParentCa
        Credential          = $cred
        CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
        KeyLength           = 4096
        HashAlgorithmName   = 'SHA256'
        ValidityPeriod      = 'Years'
        ValidityPeriodUnits = $ValidityYears
        Force               = $true
    }
    Install-AdcsCertificationAuthority @params | Out-Null

    Install-LabIisPki
    Copy-LabRootArtifacts -RootHost 'root01.corp.test' -RootUser $RootUser -RootPassword $RootPassword
    Set-LabCaPublication -CaName $CommonName

    $src = "$env:SystemRoot\System32\CertSrv\CertEnroll"
    Copy-Item "$src\*.crt", "$src\*.crl" C:\inetpub\wwwroot\pki\ -Force
    Write-LabLog 'enterprise CA installed; root artifacts must already be in C:\inetpub\wwwroot\pki'
}

Export-ModuleMember -Function *
