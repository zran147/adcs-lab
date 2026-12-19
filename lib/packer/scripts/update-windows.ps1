# Install the latest cumulative updates before baseline.ps1 disables Windows
# Update. Run this twice with a restart between passes so .NET/servicing
# updates that appear after the first CU are also applied.

$ErrorActionPreference = 'Stop'

if ($env:INSTALL_UPDATES -eq 'false') {
    Write-Host 'Windows Update disabled for this box (ESC15 legacy build); skipping.'
    exit 0
}

Write-Host 'Enabling Windows Update services...'
Set-Service -Name wuauserv -StartupType Automatic -ErrorAction SilentlyContinue
Set-Service -Name UsoSvc -StartupType Automatic -ErrorAction SilentlyContinue

# Give the post-Guest Additions reboot time to finish CBS/servicing work.
Start-Sleep -Seconds 60

# Start-Service waits indefinitely when wuauserv is stuck in StartPending.
# Use sc.exe and a bounded poll so a broken image fails fast instead of
# consuming the provisioner's two-hour timeout.
& sc.exe start wuauserv | Out-Null
$deadline = (Get-Date).AddMinutes(10)
while ((Get-Date) -lt $deadline) {
    $svc = Get-Service -Name wuauserv -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') { break }
    Start-Sleep -Seconds 5
}
$svc = Get-Service -Name wuauserv -ErrorAction SilentlyContinue
if (-not $svc -or $svc.Status -ne 'Running') {
    $state = if ($svc) { $svc.Status } else { 'missing' }
    throw "Windows Update service did not reach Running (status: $state)."
}
& sc.exe start UsoSvc | Out-Null

# Remove any inherited update policy from the base box.
Remove-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -Recurse -Force -ErrorAction SilentlyContinue

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
    Install-PackageProvider -Name NuGet -Force -Scope AllUsers
}
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction SilentlyContinue

if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
    Write-Host 'Installing PSWindowsUpdate from PSGallery...'
    Install-Module -Name PSWindowsUpdate -Scope AllUsers -Force -Confirm:$false -SkipPublisherCheck -AllowClobber
}

Import-Module -Name PSWindowsUpdate -Force

Write-Host 'Scanning and installing updates...'
$updateJob = Start-Job -ScriptBlock {
    Import-Module -Name PSWindowsUpdate -Force
    Get-WindowsUpdate -AcceptAll -Install -IgnoreReboot
}
if (-not (Wait-Job $updateJob -Timeout 5400)) {
    Stop-Job $updateJob
    Remove-Job $updateJob -Force
    throw 'Windows Update scan/install timed out after 90 minutes.'
}
Receive-Job $updateJob -ErrorAction Continue | Out-Host
$updateState = $updateJob.State
Remove-Job $updateJob -Force
if ($updateState -eq 'Failed') { throw 'Windows Update job failed.' }

Write-Host 'Update pass complete.'
