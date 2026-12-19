# Complete the two-tier PKI and seed ESC1 after CA01 has joined the domain.
#
# Runs on DC01, which has a domain token and can reach CA01/ROOT01 with
# WinRM. CA01 may be freshly joined with no AD CS configuration.
#
# This is the DC01-driven half of `lab.ps1 up`; it replaces the scheduled-task
# path that queues on this image.

$ErrorActionPreference = 'Stop'

$Domain   = 'corp.test'
$DcIp     = '10.213.1.10'
$CaHost   = 'ca01.corp.test'
$CaName   = 'CORP-CA'
$RootHost = 'root01.corp.test'
$RootCa   = 'CORP-ROOT'
$RootUser = 'CORP\adcsadmin'
$Password = 'Passw0rd!'
$Template = 'User'

function Write-Step {
    param([string] $Message)
    Write-Host "[pki] $Message" -ForegroundColor Cyan
}

$secure = ConvertTo-SecureString $Password -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('CORP\adcsadmin', $secure)
$rootCred = New-Object System.Management.Automation.PSCredential($RootUser, $secure)

Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Wait-LabHealthy -Domain $Domain -DcIp $DcIp

function Invoke-Ca {
    param([scriptblock] $ScriptBlock, [object[]] $ArgumentList = @())
    Invoke-Command -ComputerName $CaHost -Credential $cred -Authentication Negotiate `
        -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList
}

function Invoke-Root {
    param([scriptblock] $ScriptBlock, [object[]] $ArgumentList = @())
    Invoke-Command -ComputerName $RootHost -Credential $rootCred -Authentication Negotiate `
        -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList
}

# --------------------------------------------------------------------------
# 1. Read the root certificate/CRL and stage them on CA01 before installing
#    the subordinate. CertSvc checks revocation of its own certificate at
#    startup, so the root CRL must be reachable first.
# --------------------------------------------------------------------------
Write-Step "reading root certificate/CRL from $RootHost"
$rootPayload = Invoke-Root -ScriptBlock {
    $crt = Get-ChildItem 'C:\Windows\System32\CertSrv\CertEnroll\*.crt' |
        Where-Object { $_.Name -match 'CORP-ROOT' } | Select-Object -First 1
    $crl = Get-ChildItem 'C:\Windows\System32\CertSrv\CertEnroll\*.crl' |
        Where-Object { $_.Name -match 'CORP-ROOT' } | Select-Object -First 1
    if (-not $crt -or -not $crl) { throw 'Root certificate/CRL not found on ROOT01' }
    [pscustomobject]@{
        CrtName = $crt.Name
        Crt     = [Convert]::ToBase64String([IO.File]::ReadAllBytes($crt.FullName))
        CrlName = $crl.Name
        Crl     = [Convert]::ToBase64String([IO.File]::ReadAllBytes($crl.FullName))
    }
}
$rootPayload = @($rootPayload)[-1]
[IO.File]::WriteAllBytes('C:\Windows\Temp\corp-root.crt', [Convert]::FromBase64String($rootPayload.Crt))
[IO.File]::WriteAllBytes('C:\Windows\Temp\corp-root.crl', [Convert]::FromBase64String($rootPayload.Crl))

$prep = Invoke-Ca -ScriptBlock {
    param($CrtName, $CrtB64, $CrlName, $CrlB64, $CaName, $ParentCa, $RootUser, $RootPassword)
    $ErrorActionPreference = 'Stop'

    Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null
    Install-WindowsFeature Web-Server -IncludeManagementTools | Out-Null
    New-Item -ItemType Directory -Force C:\inetpub\wwwroot\pki | Out-Null
    New-Item -ItemType Directory -Force C:\Windows\System32\CertSrv\CertEnroll | Out-Null

    $crtPath = 'C:\Windows\Temp\corp-root.crt'
    $crlPath = 'C:\Windows\Temp\corp-root.crl'
    [IO.File]::WriteAllBytes($crtPath, [Convert]::FromBase64String($CrtB64))
    [IO.File]::WriteAllBytes($crlPath, [Convert]::FromBase64String($CrlB64))
    Copy-Item $crtPath "C:\inetpub\wwwroot\pki\$CrtName" -Force
    Copy-Item $crlPath "C:\inetpub\wwwroot\pki\$CrlName" -Force
    Copy-Item $crlPath "C:\Windows\System32\CertSrv\CertEnroll\$CrlName" -Force
    certutil -addstore -f Root $crtPath | Out-Null

    Import-Module WebAdministration
    foreach ($mime in @(
        @('.crl', 'application/pkix-crl'),
        @('.crt', 'application/x-x509-ca-cert')
    )) {
        try {
            Add-WebConfigurationProperty -PSPath IIS:\ -Filter system.webServer/staticContent `
                -Name '.' -Value @{ fileExtension = $mime[0]; mimeType = $mime[1] } -ErrorAction Stop
        }
        catch {
            if ($_.Exception.Message -notmatch 'duplicate') { throw }
        }
    }

    certutil -ping 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { return 'RUNNING' }

    # A previous run may have installed the CA certificate but left the setup
    # suspended. Finish that instead of creating a second request.
    $caCert = Get-ChildItem Cert:\LocalMachine\My |
        Where-Object { $_.Subject -match "CN=$CaName" -and $_.HasPrivateKey } |
        Select-Object -First 1
    if ($caCert) {
        $status = (certutil -getreg CA\SetupStatus 2>&1 | Out-String)
        if ($status -match 'REG_DWORD = ([0-9a-f]+)') {
            $value = [Convert]::ToInt32($matches[1], 16)
            if ($value -ne 1) { certutil -setreg CA\SetupStatus 1 | Out-Null }
        }
        Start-Service CertSvc -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 5
        certutil -ping 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { return 'RUNNING' }
    }

    $secure = ConvertTo-SecureString $RootPassword -AsPlainText -Force
    $parentCred = New-Object System.Management.Automation.PSCredential($RootUser, $secure)
    $params = @{
        CAType              = 'EnterpriseSubordinateCA'
        CACommonName        = $CaName
        ParentCA            = $ParentCa
        Credential          = $parentCred
        CryptoProviderName  = 'RSA#Microsoft Software Key Storage Provider'
        KeyLength           = 4096
        HashAlgorithmName   = 'SHA256'
        Force               = $true
    }
    Install-AdcsCertificationAuthority @params | Out-Null
    return 'REQUESTED'
} -ArgumentList @(
    $rootPayload.CrtName, $rootPayload.Crt, $rootPayload.CrlName, $rootPayload.Crl,
    $CaName, "$RootHost\$RootCa", $RootUser, $Password
)
$prepState = @($prep)[-1]

if ($prepState -eq 'REQUESTED') {
    $requestId = Invoke-Ca -ScriptBlock {
        $out = certutil -getreg CA\RequestId 2>&1 | Out-String
        if ($out -match 'RequestId REG_DWORD = (\d+)') { return [int]$matches[1] }
        throw 'CA request ID was not found'
    }
    $requestId = @($requestId)[-1]

    Write-Step "issuing subordinate request $requestId on $RootCa"
    $issue = Invoke-Root -ScriptBlock {
        param($RootCa, $RequestId)
        certutil -config "$env:COMPUTERNAME\$RootCa" -resubmit $RequestId 2>&1
    } -ArgumentList @($RootCa, $requestId)
    $issueText = @($issue) -join "`n"
    if ($issueText -notmatch 'Certificate issued') {
        throw "Parent CA did not issue request ${requestId}: $issueText"
    }

    $certB64 = Invoke-Root -ScriptBlock {
        param($RootCa, $RequestId)
        $path = 'C:\Windows\Temp\corp-ca.cer'
        Remove-Item $path -Force -ErrorAction SilentlyContinue
        $p = Start-Process certreq.exe -ArgumentList @(
            '-retrieve', '-f', '-config', "$env:COMPUTERNAME\$RootCa", $RequestId, $path
        ) -NoNewWindow -PassThru
        if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'certreq retrieve timed out' }
        if (-not (Test-Path $path)) { throw 'certreq retrieve produced no file' }
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
    } -ArgumentList @($RootCa, $requestId)
    $certB64 = @($certB64)[-1]
    [IO.File]::WriteAllBytes('C:\Windows\Temp\corp-ca.cer', [Convert]::FromBase64String($certB64))

    Write-Step "installing the CA certificate on $CaHost"
    $install = Invoke-Ca -ScriptBlock {
        param($CertB64)
        $path = 'C:\Windows\Temp\corp-ca.cer'
        [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($CertB64))
        $thumb = (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($path)).Thumbprint
        $p = Start-Process certutil.exe -ArgumentList @('-f', '-Silent', '-installCert', $path) -NoNewWindow -PassThru
        if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'certutil -installCert timed out' }
        $installed = Get-ChildItem Cert:\LocalMachine\My |
            Where-Object { $_.Thumbprint -eq $thumb -and $_.HasPrivateKey } |
            Select-Object -First 1
        if (-not $installed) { throw "CA certificate $thumb was not installed with a private key" }
        $status = (certutil -getreg CA\SetupStatus 2>&1 | Out-String)
        if ($status -match 'REG_DWORD = ([0-9a-f]+)') {
            $value = [Convert]::ToInt32($matches[1], 16)
            if ($value -ne 1) { certutil -setreg CA\SetupStatus 1 | Out-Null }
        }
        Start-Service CertSvc -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 5
        certutil -ping 2>&1
        if ($LASTEXITCODE -ne 0) { throw 'CertSvc did not start after installing the CA certificate' }
    } -ArgumentList @($certB64)
}
else {
    Write-Step "CA $CaName is already running"
}

# --------------------------------------------------------------------------
# 2. Configure AIA/CDP and collect the issuing CA certificate.
# --------------------------------------------------------------------------
Write-Step "configuring AIA/CDP for $CaName"
$caB64 = Invoke-Ca -ScriptBlock {
    param($CaName)
    Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
    Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force
    try {
        Set-LabCaPublication -CaName $CaName
    }
    catch {
        Start-Sleep -Seconds 5
        Restart-Service CertSvc -Force
        Start-Sleep -Seconds 5
        certutil -crl | Out-Null
    }
    $src = 'C:\Windows\System32\CertSrv\CertEnroll'
    Copy-Item "$src\*.crt", "$src\*.crl" C:\inetpub\wwwroot\pki -Force
    $caCert = Get-ChildItem "$src\*.crt" |
        Where-Object { $_.Name -match $CaName } | Select-Object -First 1
    if (-not $caCert) { throw 'Issuing CA certificate was not generated' }
    [Convert]::ToBase64String([IO.File]::ReadAllBytes($caCert.FullName))
} -ArgumentList @($CaName)
$caB64 = @($caB64)[-1]
[IO.File]::WriteAllBytes('C:\Windows\Temp\corp-ca-active.crt', [Convert]::FromBase64String($caB64))

# --------------------------------------------------------------------------
# 3. Publish the root and issuing CA to AD and create the enrollment service.
#    Run these on DC01: certutil -dspublish through a remote WinRM session
#    fails the LDAP bind with 0x800704dc.
# --------------------------------------------------------------------------
Write-Step 'publishing AD trust'
$rootPath = 'C:\Windows\Temp\corp-root.crt'
$caPath = 'C:\Windows\Temp\corp-ca-active.crt'

foreach ($store in @('Root', 'CA', 'My')) {
    Get-ChildItem "Cert:\LocalMachine\$store" -ErrorAction SilentlyContinue |
        Where-Object { $_.Subject -match 'CN=CORP-CA' } |
        ForEach-Object { Remove-Item $_.PSPath -Force -ErrorAction SilentlyContinue }
}

& certutil.exe -dspublish -f $rootPath RootCA | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'certutil -dspublish RootCA failed' }
& certutil.exe -dspublish -f $caPath SubCA | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'certutil -dspublish SubCA failed' }
& certutil.exe -dspublish -f $caPath NTAuthCA | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'certutil -dspublish NTAuthCA failed' }

& certutil.exe -addstore -f -enterprise NTAuth $caPath | Out-Null
& certutil.exe -addstore -f Root $rootPath | Out-Null
& certutil.exe -addstore -f CA $caPath | Out-Null

$caBytes = [IO.File]::ReadAllBytes($caPath)
$cfg = 'CN=Public Key Services,CN=Services,CN=Configuration,DC=corp,DC=test'
$nt = "CN=NTAuthCertificates,$cfg"
Set-ADObject -Identity $nt -Replace @{ cACertificate = ,$caBytes }

$esBase = "CN=Enrollment Services,$cfg"
$dn = "CN=$CaName,$esBase"
$exists = $null
try { $exists = Get-ADObject -Identity $dn -ErrorAction Stop } catch { }
if (-not $exists) {
    New-ADObject -Type pKIEnrollmentService -Name $CaName -Path $esBase -OtherAttributes @{
        dNSHostName          = $CaHost
        cACertificate        = $caBytes
        certificateTemplates = @($Template, 'KerberosAuthentication')
    } | Out-Null
}
else {
    Set-ADObject -Identity $dn -Replace @{
        dNSHostName          = $CaHost
        cACertificate        = ,$caBytes
        certificateTemplates = @($Template, 'KerberosAuthentication')
    }
}

# --------------------------------------------------------------------------
# 4. Seed ESC1 in AD and publish the template on the issuing CA.
# --------------------------------------------------------------------------
Write-Step 'seeding ESC1'
Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
Set-LabDcServer -Server $DcIp
Set-LabTemplate -Name $Template -Properties @{
    'msPKI-Certificate-Name-Flag' = 1
    'msPKI-Enrollment-Flag'       = 0
    'msPKI-RA-Signature'          = 0
    'pKIExtendedKeyUsage'         = @(
        '1.3.6.1.5.5.7.3.2',
        '1.3.6.1.4.1.311.20.2.2'
    )
}

Invoke-Ca -ScriptBlock {
    param($Template, $CaName)
    Import-Module C:\Windows\Temp\AdcsLab.Common.psm1 -Force
    Import-Module C:\Windows\Temp\AdcsLab.Pki.psm1 -Force
    Wait-LabHealthy -Domain 'corp.test' -DcIp '10.213.1.10'
    Publish-LabTemplate -Name $Template
    Write-LabSeedMarker -Esc 1 -Variant 'vulnerable' -Details @{
        template   = $Template
        nameFlag   = 1
        ca         = $CaName
        enrollment = 'Domain Users (default)'
    }
} -ArgumentList @($Template, $CaName) | Out-Null

# --------------------------------------------------------------------------
# 5. Reissue the DC's KerberosAuthentication certificate from the new CA.
# --------------------------------------------------------------------------
Write-Step 'issuing DC KDC certificate'
Get-ChildItem Cert:\LocalMachine\My |
    Where-Object { [string]::IsNullOrWhiteSpace($_.Subject) } |
    Remove-Item -Force -ErrorAction SilentlyContinue

$inf = @'
[Version]
Signature="$Windows NT$"

[NewRequest]
Subject = "CN=DC01.corp.test"
KeyLength = 2048
Exportable = FALSE
MachineKeySet = TRUE
SMIME = FALSE
PrivateKeyArchive = FALSE
UserProtected = FALSE
UseExistingKeySet = FALSE
RequestType = PKCS10
HashAlgorithm = SHA256

[RequestAttributes]
CertificateTemplate = KerberosAuthentication
'@
Set-Content -LiteralPath C:\Windows\Temp\kdc-new.inf -Value $inf -Encoding ASCII
Remove-Item C:\Windows\Temp\kdc-new.req, C:\Windows\Temp\kdc-new.cer, C:\Windows\Temp\kdc-new.rsp -Force -ErrorAction SilentlyContinue
& certreq.exe -new -machine -f -q C:\Windows\Temp\kdc-new.inf C:\Windows\Temp\kdc-new.req
if ($LASTEXITCODE -ne 0) { throw 'certreq -new failed for the KDC certificate' }
& certreq.exe -submit -AdminForceMachine -config "$CaHost\$CaName" C:\Windows\Temp\kdc-new.req C:\Windows\Temp\kdc-new.cer
if ($LASTEXITCODE -ne 0) { throw 'certreq -submit failed for the KDC certificate' }
& certreq.exe -accept -machine C:\Windows\Temp\kdc-new.cer
if ($LASTEXITCODE -ne 0) { throw 'certreq -accept failed for the KDC certificate' }
Restart-Service Kdc -Force
Start-Sleep -Seconds 3

# --------------------------------------------------------------------------
# 6. Final health check.
# --------------------------------------------------------------------------
Write-Step 'checking the PKI'
$ping = Invoke-Ca -ScriptBlock {
    certutil -ping 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'CA ping failed' }
}
$ping | Out-Null
Get-Service Kdc | Format-Table Name, Status -AutoSize
Write-Step 'two-tier PKI complete'
