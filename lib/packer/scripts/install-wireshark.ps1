# Install pinned Wireshark (4.6.10) for the v2 ETW capture path.
#
# Build-time environment:
#   INSTALL_WIRESHARK = true|false
#   WIRESHARK_URL     = MSI URL
#   WIRESHARK_SHA256  = optional SHA-256 of the MSI

$ErrorActionPreference = 'Stop'

if ($env:INSTALL_WIRESHARK -eq 'false') {
    Write-Host 'Wireshark install skipped (INSTALL_WIRESHARK=false).'
    exit 0
}

$url = $env:WIRESHARK_URL
if (-not $url) { throw 'WIRESHARK_URL is empty.' }

$msi = Join-Path $env:TEMP 'Wireshark-4.6.10-x64.msi'
$shared = '\\VBoxSrv\isos\Wireshark-4.6.10-x64.msi'
if (Test-Path -LiteralPath $shared) {
    Write-Host "Copying Wireshark MSI from $shared"
    Copy-Item -LiteralPath $shared -Destination $msi -Force
}
else {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $msi -UseBasicParsing
}

if ($env:WIRESHARK_SHA256) {
    $actual = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash.ToLowerInvariant()
    $expected = $env:WIRESHARK_SHA256.ToLowerInvariant().Replace('sha256:', '')
    if ($actual -ne $expected) {
        Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue
        throw "Wireshark checksum mismatch: expected $expected, got $actual"
    }
    Write-Host "Checksum OK: $actual"
}
else {
    Write-Warning 'WIRESHARK_SHA256 is empty; installing without an integrity check.'
}

$process = Start-Process -FilePath msiexec.exe `
    -ArgumentList @('/i', $msi, '/qn', '/norestart', 'ADDLOCAL=All') -Wait -PassThru
if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 3010) {
    throw "Wireshark installer exited with $($process.ExitCode)"
}

Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue

$etwdumpCandidates = @(
    'C:\Program Files\Wireshark\extcap\etwdump.exe',
    'C:\Program Files\Wireshark\etwdump.exe'
)
$etwdump = $etwdumpCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($etwdump) {
    Write-Host "etwdump extcap is present: $etwdump"
}
else {
    throw "Wireshark installed, but etwdump.exe was not found in $($etwdumpCandidates -join ' or '). Check the MSI/features."
}
