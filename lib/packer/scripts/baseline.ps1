# Baseline hardening-for-analysis settings for the ADCS lab box.
#
# The box deliberately disables update/AV/telemetry so lab behaviour does not
# drift under the operator. This is a disposable lab image, not a template for
# production.

$ErrorActionPreference = 'Stop'

function Set-RegDword {
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [Parameter(Mandatory = $true)][string] $Name,
        [Parameter(Mandatory = $true)][int] $Value
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType DWord -Value $Value -Force | Out-Null
}

# --- Deterministic clock ----------------------------------------------------
Set-TimeZone -Id 'UTC'

# --- Windows Update off -----------------------------------------------------
$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$au = Join-Path $wu 'AU'
Set-RegDword -Path $au -Name 'NoAutoUpdate' -Value 1
Set-RegDword -Path $au -Name 'AUOptions' -Value 1
Set-RegDword -Path $wu -Name 'DoNotConnectToWindowsUpdateInternetLocations' -Value 1
Set-RegDword -Path $wu -Name 'DisableWindowsUpdateAccess' -Value 1

try {
    Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
    Set-Service -Name wuauserv -StartupType Disabled
}
catch {
    Write-Warning "Could not disable wuauserv: $($_.Exception.Message)"
}

# --- Defender real-time scanning off ---------------------------------------
Set-RegDword -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' -Name 'DisableAntiSpyware' -Value 1
Set-RegDword -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' -Name 'DisableRealtimeMonitoring' -Value 1

try {
    Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
    Set-MpPreference -DisableIOAVProtection $true -ErrorAction SilentlyContinue
    Set-MpPreference -DisableScriptScanning $true -ErrorAction SilentlyContinue
    Set-MpPreference -DisableBehaviorMonitoring $true -ErrorAction SilentlyContinue
    Set-MpPreference -MAPSReporting Disabled -ErrorAction SilentlyContinue
    Set-MpPreference -SubmitSamplesConsent NeverSend -ErrorAction SilentlyContinue
}
catch {
    Write-Warning "Set-MpPreference failed: $($_.Exception.Message)"
}

try {
    cmd.exe /c sc.exe config WinDefend start= disabled | Out-Null
    cmd.exe /c sc.exe stop WinDefend | Out-Null
}
catch {
    Write-Warning "Could not stop WinDefend: $($_.Exception.Message)"
}

# --- Telemetry off ----------------------------------------------------------
Set-RegDword -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -Value 0
try {
    Stop-Service -Name DiagTrack -Force -ErrorAction SilentlyContinue
    Set-Service -Name DiagTrack -StartupType Disabled
}
catch {
    Write-Warning "Could not disable DiagTrack: $($_.Exception.Message)"
}

# --- RDP for the operator ---------------------------------------------------
Set-RegDword -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0
try {
    Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction Stop
}
catch {
    Write-Warning "Could not enable the Remote Desktop firewall group: $($_.Exception.Message)"
}

# --- Desktop quality-of-life ------------------------------------------------
Set-RegDword -Path 'HKLM:\SOFTWARE\Microsoft\ServerManager' -Name 'DoNotOpenServerManagerAtLogon' -Value 1
Set-RegDword -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'EnableLUA' -Value 0
Set-RegDword -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'HideFileExt' -Value 0

try {
    powercfg.exe /hibernate off | Out-Null
    powercfg.exe /setactive SCHEME_MIN | Out-Null
}
catch {
    Write-Warning "Could not adjust power settings: $($_.Exception.Message)"
}

# --- Do not let Windows restart under a lab run -----------------------------
Set-RegDword -Path $au -Name 'NoAutoRebootWithLoggedOnUsers' -Value 1

Write-Host 'Baseline settings applied.'
