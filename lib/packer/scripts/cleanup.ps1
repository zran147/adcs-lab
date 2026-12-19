# Remove build-only files before sysprep. Keep the box small and free of
# installer artefacts and answer-file logs.

$ErrorActionPreference = 'Stop'

$paths = @(
    'C:\Users\Administrator\AppData\Local\Temp\*',
    'C:\Windows\SoftwareDistribution\Download\*',
    'C:\Windows\Panther\*',
    'C:\Windows\Logs\DISM\*',
    'C:\Windows\Logs\CBS\*'
)

# Do not delete Packer's current provisioner env file: the provisioner
# dot-sources it after this script returns. sysprep.bat removes what remains.
Get-ChildItem -LiteralPath 'C:\Windows\Temp' -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike 'packer-*' } |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

foreach ($path in $paths) {
    Remove-Item -Path $path -Recurse -Force -ErrorAction SilentlyContinue
}

$history = Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
Remove-Item -LiteralPath $history -Force -ErrorAction SilentlyContinue

Clear-RecycleBin -Force -ErrorAction SilentlyContinue
Write-Host 'Build artefacts cleaned.'
