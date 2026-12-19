# Download the baseline ISO into isos/ and build + register the VirtualBox box.
#
# This is the one-command path for the Windows host:
#   .\build-baseline.ps1
#
# It expects VirtualBox 7.1+, Vagrant, and Packer on PATH. The ISO cache and the
# Packer output are gitignored. Run from an elevated shell the first time so
# VirtualBox can create host-only adapters.

[CmdletBinding()]
param(
    [string] $IsoPath,
    [switch] $SkipWireshark,
    [switch] $SkipUpdates,
    [switch] $SkipBoxAdd,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not $IsoPath) {
    $IsoPath = Join-Path $PSScriptRoot '..\..\isos\SERVER_EVAL_x64FRE_en-us.iso'
}

function Write-Step {
    param([string] $Message)
    Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $Message" -ForegroundColor Cyan
}

Write-Step "ISO cache: $IsoPath"
$iso = & (Join-Path $PSScriptRoot 'get-iso.ps1') -Destination $IsoPath
if (-not $iso) { throw 'get-iso.ps1 did not return an ISO record.' }

Write-Step "Building the baseline box from $($iso.Sha256)"
& (Join-Path $PSScriptRoot 'build.ps1') -IsoPath $iso.Path -SkipWireshark:$SkipWireshark -SkipUpdates:$SkipUpdates -Force:$Force

$box = Join-Path $PSScriptRoot 'out\windows-2022-baseline.box'
if (-not (Test-Path -LiteralPath $box)) {
    throw "Packer finished but $box is missing."
}

if (-not $SkipBoxAdd) {
    Write-Step "Registering adcs-lab/windows-2022-baseline"
    & vagrant box add adcs-lab/windows-2022-baseline $box --force
    if ($LASTEXITCODE -ne 0) { throw 'vagrant box add failed.' }

    Write-Step 'Installed boxes:'
    & vagrant box list
}

Write-Step 'Done.'
