# Install the offline cumulative update for Windows Server 2022.
# Windows Update's service hangs on the evaluation image, so the LCU is
# injected as an MSU instead of using the online update stack.

$ErrorActionPreference = 'Stop'

if ($env:INSTALL_LCU -eq 'false') {
    Write-Host 'Offline LCU disabled for this box; skipping.'
    exit 0
}

$msu = 'C:\Windows\Temp\windows10.0-kb5131090-x64.msu'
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

$log = 'C:\Windows\Temp\offline-lcu-dism.log'
Remove-Item $log -Force -ErrorAction SilentlyContinue
$extract = 'C:\Windows\Temp\lcu-extract'
Remove-Item $extract -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $extract | Out-Null

Write-Host "Expanding offline LCU: $msu"
$expand = Start-Process -FilePath 'expand.exe' -ArgumentList @('-F:*', $msu, $extract) -Wait -PassThru
if ($expand.ExitCode -ne 0) {
    throw "Failed to expand the offline LCU (exit $($expand.ExitCode))."
}

$lcu = Get-ChildItem -LiteralPath $extract -Filter 'Windows10.0-KB*.cab' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $lcu) { throw 'No LCU CAB found inside the offline LCU.' }

Write-Host "Installing LCU package: $($lcu.Name)"
$p = Start-Process -FilePath 'dism.exe' -ArgumentList @(
    '/Online',
    '/Add-Package',
    "/PackagePath:$($lcu.FullName)",
    '/Quiet',
    '/NoRestart',
    "/LogPath:$log"
) -Wait -PassThru

if ($p.ExitCode -ne 0 -and $p.ExitCode -ne 3010) {
    if (Test-Path -LiteralPath $log) {
        Get-Content -LiteralPath $log -Tail 80 | Write-Host
    }
    throw "DISM failed to install the LCU (exit $($p.ExitCode))."
}

Write-Host "Offline LCU installed (DISM exit $($p.ExitCode))."
