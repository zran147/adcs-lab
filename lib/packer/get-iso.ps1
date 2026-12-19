# Download the Windows Server 2022 evaluation ISO into the local isos/ cache.
#
# The ISO is intentionally not committed: `isos/` is in .gitignore. This script
# is the reproducible way to fetch it. `build-baseline.ps1` calls it before the
# Packer build.
#
# The SHA-256 default is the known hash for the Microsoft evaluation ISO when
# this recipe was written. If Microsoft replaces the ISO, the size check still
# catches truncation; a hash mismatch is a warning unless -EnforceHash is used.
# The actual hash is written to isos\checksums.txt.

[CmdletBinding()]
param(
    [string] $Destination,
    [string] $Url = 'https://software-static.download.prss.microsoft.com/sg/download/888969d5-f34g-4e03-ac9d-1f9786c66749/SERVER_EVAL_x64FRE_en-us.iso',
    [string] $ExpectedSha256 = '3e4fa6d8507b554856fc9ca6079cc402df11a8b79344871669f0251535255325',
    [long] $ExpectedSize = 5044094976,
    [switch] $Force,
    [switch] $EnforceHash
)

$ErrorActionPreference = 'Stop'

if (-not $Destination) {
    $Destination = Join-Path $PSScriptRoot '..\..\isos\SERVER_EVAL_x64FRE_en-us.iso'
}

$Destination = [System.IO.Path]::GetFullPath($Destination)
$dir = Split-Path -Parent $Destination
New-Item -ItemType Directory -Force -Path $dir | Out-Null

function Get-FileSize {
    param([string] $Path)
    if (Test-Path -LiteralPath $Path) { (Get-Item -LiteralPath $Path).Length } else { 0 }
}

$size = Get-FileSize $Destination
if ($Force -and (Test-Path -LiteralPath $Destination)) {
    Write-Host "Removing existing $Destination (-Force)..."
    Remove-Item -LiteralPath $Destination -Force
    $size = 0
}

if ($size -gt $ExpectedSize) {
    throw "Existing file is larger than the expected $ExpectedSize bytes. Remove it or pass -Force."
}

if ($size -eq $ExpectedSize) {
    Write-Host "ISO already present with the expected size: $Destination"
}
else {
    if ($size -gt 0) {
        Write-Host "Resuming at $size bytes..."
    }
    else {
        Write-Host "Downloading $Url"
    }

    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        $curlArgs = @(
            '--fail', '--location', '--retry', '5', '--retry-delay', '5',
            '--retry-all-errors', '--silent', '--show-error'
        )
        if ($size -gt 0) { $curlArgs += @('--continue-at', '-') }
        $curlArgs += @('--output', $Destination, $Url)
        & curl.exe @curlArgs
        if ($LASTEXITCODE -ne 0) {
            throw "curl.exe failed with exit $LASTEXITCODE. Re-run to resume, or pass -Force."
        }
    }
    else {
        Write-Host 'curl.exe not found; using Start-BitsTransfer.'
        Start-BitsTransfer -Source $Url -Destination $Destination -Description 'Windows Server 2022 ISO'
    }

    $size = Get-FileSize $Destination
    if ($size -ne $ExpectedSize) {
        throw "Downloaded size is $size bytes; expected $ExpectedSize. Re-run to resume, or pass -Force."
    }
}

$hash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "SHA-256: $hash"

if ($ExpectedSha256 -and $hash -ne $ExpectedSha256.ToLowerInvariant()) {
    $message = "ISO hash does not match the expected value.`n  expected: $($ExpectedSha256.ToLowerInvariant())`n  actual:   $hash"
    if ($EnforceHash) { throw $message }
    Write-Warning $message
    Write-Warning 'Proceeding with the actual hash; Packer will pin it for this build.'
}

$record = @(
    "url=$Url",
    "path=$Destination",
    "size=$size",
    "sha256=$hash",
    "checked=$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
) -join "`n"
Set-Content -LiteralPath (Join-Path $dir 'checksums.txt') -Value $record -Encoding UTF8

Write-Host "ISO ready: $Destination"
[pscustomobject]@{
    Path   = $Destination
    Size   = $size
    Sha256 = $hash
}
