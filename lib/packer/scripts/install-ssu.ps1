# Install the servicing stack update (SSU) from the offline LCU MSU.
# A reboot follows before the cumulative update is installed.

$ErrorActionPreference = 'Stop'

if ($env:INSTALL_LCU -eq 'false') {
    Write-Host 'Offline LCU disabled for this box; skipping SSU.'
    exit 0
}

$msu = 'C:\Windows\Temp\windows10.0-kb5131090-x64.msu'
$extract = 'C:\Windows\Temp\lcu-extract'

if (-not (Test-Path -LiteralPath $msu)) {
    $shared = '\\VBoxSrv\isos\windows10.0-kb5131090-x64.msu'
    if (Test-Path -LiteralPath $shared) {
        Write-Host "Copying offline LCU from $shared"
        Copy-Item -LiteralPath $shared -Destination $msu -Force
    }
}
if (-not (Test-Path -LiteralPath $msu)) {
    throw "Offline LCU not found: $msu (shared folder isos is not mounted)"
}

if (-not (Test-Path -LiteralPath $extract)) {
    New-Item -ItemType Directory -Force $extract | Out-Null
    Write-Host "Expanding offline LCU: $msu"
    $expand = Start-Process -FilePath 'expand.exe' -ArgumentList @('-F:*', $msu, $extract) -Wait -PassThru
    if ($expand.ExitCode -ne 0) { throw "Failed to expand the offline LCU (exit $($expand.ExitCode))." }
}

$ssu = Get-ChildItem -LiteralPath $extract -Filter 'SSU-*.cab' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ssu) { throw 'No SSU CAB found inside the offline LCU.' }

$log = 'C:\Windows\Temp\offline-ssu-dism.log'
Write-Host "Installing SSU package: $($ssu.Name)"
$p = Start-Process -FilePath 'dism.exe' -ArgumentList @(
    '/Online',
    '/Add-Package',
    "/PackagePath:$($ssu.FullName)",
    '/Quiet',
    '/NoRestart',
    "/LogPath:$log"
) -Wait -PassThru

if ($p.ExitCode -ne 0 -and $p.ExitCode -ne 3010) {
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 80 | Write-Host }
    throw "DISM failed to install the SSU (exit $($p.ExitCode))."
}

Write-Host "SSU installed (DISM exit $($p.ExitCode))."
