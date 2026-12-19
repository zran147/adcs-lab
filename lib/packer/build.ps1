# Build the VirtualBox baseline (or ESC15 legacy) box with Packer.
#
# Examples:
#   .\build.ps1 -IsoPath C:\isos\SERVER_EVAL_x64FRE_en-us.iso
#   .\build.ps1 -IsoChecksum sha256:<hex>
#   .\build.ps1 -IsoPath C:\isos\SERVER_EVAL_2024.iso -Esc15
#
# Prerequisites: Packer >= 1.11, VirtualBox 7.1+, and the ISO.

[CmdletBinding()]
param(
    [string] $IsoPath,
    [string] $IsoChecksum,
    [string] $WiresharkSha256 = '',
    [switch] $SkipWireshark,
    [switch] $SkipUpdates,
    [switch] $Esc15,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

foreach ($tool in @('packer', 'VBoxManage')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not on PATH. Install it and open a new shell."
    }
}

$packerVersion = (((& packer version) | Select-Object -First 1) -replace '^Packer v', '').Trim()
if ([version]$packerVersion -lt [version]'1.11.0') {
    throw "Packer 1.11+ is required; found $packerVersion."
}

$vboxVersion = (((& VBoxManage --version) | Select-Object -First 1) -replace '[^0-9.].*$', '').Trim()
if ([version]$vboxVersion -lt [version]'7.1.0') {
    throw "VirtualBox 7.1+ is required; found $vboxVersion."
}

if ($IsoPath) {
    if (-not (Test-Path -LiteralPath $IsoPath)) { throw "ISO not found: $IsoPath" }
    $IsoPath = (Resolve-Path -LiteralPath $IsoPath).Path
    if (-not $IsoChecksum) {
        Write-Host "Computing SHA-256 of $IsoPath ..."
        $IsoChecksum = 'sha256:' + (Get-FileHash -LiteralPath $IsoPath -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $isoUrl = 'file:///' + ($IsoPath -replace '\\', '/')
}
else {
    if (-not $IsoChecksum) {
        throw 'Pass -IsoPath or -IsoChecksum (sha256:<hex>).'
    }
    $isoUrl = ''
}

if ($Esc15) {
    $vmName = 'adcs-lab-windows-2022-esc15'
    $boxFile = 'out/windows-2022-esc15.box'
    $boxName = 'adcs-lab/windows-2022-esc15'
    Write-Host 'Building the ESC15 legacy box. The ISO must predate the November 2024 CVE-2024-49019 fix.' -ForegroundColor Yellow
}
else {
    $vmName = 'adcs-lab-windows-2022-baseline'
    $boxFile = 'out/windows-2022-baseline.box'
    $boxName = 'adcs-lab/windows-2022-baseline'
}

New-Item -ItemType Directory -Force -Path (Split-Path $boxFile -Parent) | Out-Null
$buildDir = Join-Path 'out' "packer-$vmName"
if ($Force -and (Test-Path -LiteralPath $buildDir)) {
    Remove-Item -LiteralPath $buildDir -Recurse -Force
}
if ($Force -and (Test-Path -LiteralPath $boxFile)) {
    Remove-Item -LiteralPath $boxFile -Force
}

Write-Host 'Installing Packer plugins ...'
& packer init windows-2022-baseline.pkr.hcl
if ($LASTEXITCODE -ne 0) { throw 'packer init failed.' }

$commonArgs = @(
    '-var', "vm_name=$vmName",
    '-var', "box_output=$boxFile",
    '-var', "iso_checksum=$IsoChecksum"
)
if ($isoUrl) { $commonArgs += @('-var', "iso_url=$isoUrl") }
if ($SkipWireshark) { $commonArgs += @('-var', 'install_wireshark=false') }
if ($Esc15 -or $SkipUpdates) { $commonArgs += @('-var', 'install_updates=false') }
if ($Esc15) { $commonArgs += @('-var', 'install_lcu=false') }
if ($WiresharkSha256) { $commonArgs += @('-var', "wireshark_sha256=$WiresharkSha256") }

Write-Host 'Validating the Packer configuration ...'
$validateArgs = @('validate') + $commonArgs + 'windows-2022-baseline.pkr.hcl'
& packer @validateArgs
if ($LASTEXITCODE -ne 0) { throw 'packer validate failed.' }

$packerArgs = @('build') + $commonArgs + 'windows-2022-baseline.pkr.hcl'
Write-Host "Building $vmName ..."
& packer @packerArgs
if ($LASTEXITCODE -ne 0) { throw 'packer build failed.' }

if (-not (Test-Path -LiteralPath $boxFile)) {
    throw "Packer reported success but $boxFile is missing."
}

$size = [math]::Round((Get-Item -LiteralPath $boxFile).Length / 1GB, 2)
Write-Host "Built $boxFile ($size GB)" -ForegroundColor Green
Write-Host "Next: vagrant box add $boxName $boxFile" -ForegroundColor Cyan
