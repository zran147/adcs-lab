# Install the VirtualBox Guest Additions from the ISO attached by Packer
# (guest_additions_mode = "attach"). The VM is rebooted by the following
# windows-restart provisioner.
#
# Prefer the arch-specific installer (VBoxWindowsAdditions-amd64.exe) over the
# wrapper. Capture installer output so a failure is diagnosable instead of just
# "exit 16001".

$ErrorActionPreference = 'Stop'

$isoRoot = $null
foreach ($root in @('D:\', 'E:\', 'F:\', 'G:\', 'H:\')) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    if (Get-ChildItem -LiteralPath $root -Filter 'VBoxWindowsAdditions*.exe' -ErrorAction SilentlyContinue) {
        $isoRoot = $root
        break
    }
}

if (-not $isoRoot) {
    throw 'VBoxWindowsAdditions*.exe was not found on D:–H:. Check that the Guest Additions ISO is attached.'
}

Write-Host "Guest Additions ISO root: $isoRoot"

# Trust the Oracle driver publisher certificates first.
$certDir = Join-Path $isoRoot 'cert'
$certUtil = Join-Path $certDir 'VBoxCertUtil.exe'
if ((Test-Path -LiteralPath $certUtil) -and (Test-Path -LiteralPath $certDir)) {
    Get-ChildItem -LiteralPath $certDir -Filter 'vbox*.cer' -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host "Trusting $($_.Name)"
        & $certUtil add-trusted-publisher $_.FullName --root $_.FullName
    }
}

$installers = @(
    (Join-Path $isoRoot 'VBoxWindowsAdditions-amd64.exe'),
    (Join-Path $isoRoot 'VBoxWindowsAdditions.exe')
) | Where-Object { Test-Path -LiteralPath $_ }

if (-not $installers) {
    throw "No Guest Additions installer found under $isoRoot."
}

$stdout = 'C:\Windows\Temp\vbox-ga-install.out.log'
$stderr = 'C:\Windows\Temp\vbox-ga-install.err.log'
$installed = $false

foreach ($installer in $installers) {
    Write-Host "Installing $installer /S"
    Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue

    $process = Start-Process -FilePath $installer -ArgumentList '/S' -Wait -PassThru `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr

    Write-Host "Installer exit code: $($process.ExitCode)"
    # 0 = success, 3010 = success but reboot required.
    if ($process.ExitCode -eq 0 -or $process.ExitCode -eq 3010) {
        $installed = $true
        break
    }

    Write-Warning "Installer $installer failed with $($process.ExitCode); trying the next candidate."
}

if (-not $installed) {
    $tail = @()
    foreach ($log in @($stdout, $stderr)) {
        if (Test-Path -LiteralPath $log) {
            $tail += "--- $log ---"
            $tail += (Get-Content -LiteralPath $log -Tail 40 -ErrorAction SilentlyContinue)
        }
    }
    throw ("Guest Additions installation failed.`n" + ($tail -join "`n"))
}

Write-Host 'Guest Additions installed.'
