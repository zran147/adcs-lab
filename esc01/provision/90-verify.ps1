$ErrorActionPreference = 'Stop'

$markerPath = 'C:\Windows\Temp\seed.json'
if (-not (Test-Path $markerPath)) {
    throw "seed marker missing: $markerPath"
}

$marker = Get-Content $markerPath -Raw | ConvertFrom-Json
if ($marker.esc -ne 1) {
    throw "unexpected seed marker ESC$($marker.esc)"
}

Write-Host "[adcs-lab] seed marker OK: ESC$($marker.esc) / $($marker.variant)"
