# Windows wrapper for the ESC1 lab.
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'verify', 'reset', 'snapshot', 'status', 'destroy', 'capture')]
    [string] $Command,

    [switch] $WithRoot,

    [Alias('attacker-on-host')]
    [switch] $AttackerOnHost,

    [switch] $InVm,

    [ValidateSet('libvirt', 'virtualbox')]
    [string] $Provider
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if ($Provider) { $env:ADCS_PROVIDER = $Provider }

$venv = Join-Path $env:USERPROFILE '.local\share\adcs-lab\venv\Scripts'
if (Test-Path $venv) { $env:PATH = "$venv;$env:PATH" }

function Invoke-Vagrant {
    param([Parameter(Mandatory)][string[]] $Arguments)
    & vagrant @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "vagrant $($Arguments -join ' ') failed with exit $LASTEXITCODE"
    }
}

function Invoke-VagrantRetry {
    param(
        [Parameter(Mandatory)][string[]] $Arguments,
        [int] $Retries = 4,
        [int] $DelaySeconds = 15
    )
    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        & vagrant @Arguments
        if ($LASTEXITCODE -eq 0) { return }
        if ($attempt -eq $Retries) {
            throw "vagrant $($Arguments -join ' ') failed with exit $LASTEXITCODE after $Retries attempts"
        }
        Write-Warning "vagrant $($Arguments -join ' ') failed (exit $LASTEXITCODE); retrying in $($DelaySeconds * $attempt)s"
        Start-Sleep -Seconds ($DelaySeconds * $attempt)
    }
}

function Get-LabVmState {
    param([Parameter(Mandatory)][string] $Name)
    $line = & vagrant status --machine-readable 2>$null |
        Where-Object { $_ -match ",$Name,state," } | Select-Object -First 1
    if ($line -match ",$Name,state,([^,]+)") { return $matches[1].Trim() }
    return 'unknown'
}

function Ensure-LabVmUp {
    param([Parameter(Mandatory)][string] $Name)
    $state = Get-LabVmState -Name $Name
    if ($state -eq 'running') {
        Write-Host "[up] $Name already running" -ForegroundColor DarkGray
        return $false
    }
    $isNew = $state -eq 'not_created'
    Invoke-Vagrant -Arguments @('up', $Name)
    return $isNew
}

function Invoke-LabScript {
    param(
        [Parameter(Mandatory)][string] $Vm,
        [Parameter(Mandatory)][string] $Script,
        [switch] $AllowFailure,
        [int] $Retries = 3
    )
    $path = Join-Path $PSScriptRoot "provision\$Script"
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing script: $path" }

    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        & vagrant upload $path "C:/Windows/Temp/$Script" $Vm
        $code = $LASTEXITCODE
        if ($code -eq 0) {
            & vagrant winrm $Vm -c "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Temp\$Script"
            $code = $LASTEXITCODE
        }
        if ($code -eq 0) { return }

        if ($AllowFailure) {
            Write-Warning "vagrant winrm $Vm $Script exited $code; checking the guest state."
            return
        }
        if ($attempt -eq $Retries) {
            throw "vagrant winrm $Vm $Script failed with exit $code after $Retries attempts"
        }
        Write-Warning "vagrant $Vm $Script failed (exit $code); retrying in $($attempt * 15)s"
        Start-Sleep -Seconds ($attempt * 15)
    }
}

function Test-LabDomain {
    param(
        [Parameter(Mandatory)][string] $Name,
        [int] $Retries = 3,
        [int] $DelaySeconds = 5
    )
    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        try {
            $out = & vagrant winrm $Name -c "(Get-WmiObject Win32_ComputerSystem).PartOfDomain" 2>$null
            if ($LASTEXITCODE -eq 0 -and (($out -join '') -match 'True')) { return $true }
        }
        catch {
        }
        if ($attempt -lt $Retries) { Start-Sleep -Seconds $DelaySeconds }
    }
    return $false
}

function Restart-LabDcAfterPromotion {
    $labId = Split-Path $PSScriptRoot -Leaf
    $port = (& vagrant port dc --guest 5985 2>$null | Out-String).Trim()
    if (-not $port) { throw 'Could not resolve the DC WinRM forwarded port.' }

    Write-Host "[up] rebooting DC01 via 127.0.0.1:$port to complete promotion" -ForegroundColor Cyan
    $secure = ConvertTo-SecureString 'Passw0rd!' -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential('dc01\Administrator', $secure)
    $rebooted = $false
    try {
        Invoke-Command -ComputerName 127.0.0.1 -Port ([int]$port) -Credential $cred -Authentication Negotiate `
            -ScriptBlock { shutdown.exe /r /t 0 /f } 2>&1 | Out-Host
        $rebooted = $true
    }
    catch {
        # The session normally drops while Windows is restarting. If the local
        # DSRM account cannot authenticate, fall back to a hard reset: the
        # promotion is already written and the guest is pending a reboot.
    }

    if (-not $rebooted) {
        Start-Sleep -Seconds 10
        & VBoxManage controlvm "adcs-$labId-dc" reset 2>&1 | Out-Host
    }

    $deadline = (Get-Date).AddMinutes(12)
    $ready = $false
    do {
        Start-Sleep -Seconds 15
        $status = & vagrant winrm dc -c "(Get-Service NTDS).Status" 2>$null
        if ($LASTEXITCODE -eq 0 -and (($status -join '') -match 'Running')) { $ready = $true }
    } while (-not $ready -and (Get-Date) -lt $deadline)
    if (-not $ready) { throw 'DC did not return with NTDS running after the promotion reboot.' }
}

switch ($Command) {
    'up' {
        Ensure-LabVmUp -Name 'root' | Out-Null
        Invoke-LabScript -Vm 'root' -Script '10-root.ps1' -Retries 3

        if ($AttackerOnHost) {
            $state = Join-Path $PSScriptRoot '.lab\attacker-vm.json'
            Remove-Item -LiteralPath $state -Force -ErrorAction SilentlyContinue
            Write-Host 'Attacker: Windows host (-AttackerOnHost).' -ForegroundColor Green
        }
        else {
            . (Join-Path $PSScriptRoot '..\lib\windows\AttackerVm.ps1')
            try {
                $null = Select-LabAttackerVm
            }
            catch {
                Write-Host "[up] $($_.Exception.Message)" -ForegroundColor Red
                Write-Host '[up] The root VM is up. Fix the attacker VM choice and rerun, or use -AttackerOnHost.' -ForegroundColor Yellow
                exit 2
            }
        }

        Ensure-LabVmUp -Name 'dc' | Out-Null
        if (-not (Test-LabDomain -Name 'dc')) {
            Invoke-LabScript -Vm 'dc' -Script '00-domain.ps1' -AllowFailure -Retries 1
            Start-Sleep -Seconds 10
            if (-not (Test-LabDomain -Name 'dc')) {
                Restart-LabDcAfterPromotion
                Start-Sleep -Seconds 20
            }
            if (-not (Test-LabDomain -Name 'dc')) {
                throw 'DC01 promotion did not complete.'
            }
        }
        # Always converge accounts; this is idempotent and repairs interrupted
        # runs where the DC was already promoted but 05-accounts never ran.
        Invoke-LabScript -Vm 'dc' -Script '05-accounts.ps1' -Retries 5

        # The root CA installs while workgroup. Join it after DC01 is up; the
        # join script also refreshes the lab hosts/firewall state on reruns.
        $rootWasDomain = Test-LabDomain -Name 'root'
        Invoke-LabScript -Vm 'root' -Script '05-join.ps1' -Retries 4
        if (-not $rootWasDomain -and (Test-LabDomain -Name 'root')) {
            Invoke-VagrantRetry -Arguments @('reload', 'root')
        }

        Ensure-LabVmUp -Name 'ca' | Out-Null
        $caWasDomain = Test-LabDomain -Name 'ca'
        Invoke-LabScript -Vm 'ca' -Script '05-join.ps1' -Retries 4
        if (-not $caWasDomain -and (Test-LabDomain -Name 'ca')) {
            Invoke-VagrantRetry -Arguments @('reload', 'ca')
        }

        # Keep the guest modules current even when DC/CA were already running.
        foreach ($mod in @('AdcsLab.Common.psm1', 'AdcsLab.Pki.psm1', 'AdcsLab.Seeds.psm1')) {
            $src = Join-Path (Split-Path $PSScriptRoot -Parent) "lib\ps\$mod"
            Invoke-VagrantRetry -Arguments @('upload', $src, "C:/Windows/Temp/$mod", 'dc')
            Invoke-VagrantRetry -Arguments @('upload', $src, "C:/Windows/Temp/$mod", 'ca')
        }

        # The subordinate CA request is created on CA01, but issuing the
        # pending request and publishing AD trust need a domain token. Run the
        # completion from DC01 so every remote call has a real domain logon.
        $completion = Join-Path $PSScriptRoot 'provision\15-ca-complete.ps1'
        Invoke-VagrantRetry -Arguments @('upload', $completion, 'C:/Windows/Temp/15-ca-complete.ps1', 'dc')
        Invoke-VagrantRetry -Arguments @('winrm', 'dc', '-c', 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Temp\15-ca-complete.ps1')

        Ensure-LabVmUp -Name 'ws' | Out-Null
        $wsWasDomain = Test-LabDomain -Name 'ws'
        Invoke-LabScript -Vm 'ws' -Script '05-join.ps1' -Retries 4
        if (-not $wsWasDomain -and (Test-LabDomain -Name 'ws')) {
            Invoke-VagrantRetry -Arguments @('reload', 'ws')
        }

        if (-not $WithRoot) { Invoke-VagrantRetry -Arguments @('halt', 'root') }
        Invoke-VagrantRetry -Arguments @('snapshot', 'save', '-f', 'clean') -Retries 2
    }
    'verify' {
        if ($InVm) {
            $code = 2
            try {
                . (Join-Path $PSScriptRoot '..\lib\windows\InVmVerify.ps1')
                $code = Invoke-LabVerifyInVm -LabRoot $PSScriptRoot
            }
            catch {
                Write-Host "[invm] $($_.Exception.Message)" -ForegroundColor Red
                $code = 2
            }
            exit $code
        }

        & (Join-Path $PSScriptRoot 'attack\verify.ps1')
        exit $LASTEXITCODE
    }
    'reset' {
        Invoke-Vagrant -Arguments @('snapshot', 'restore', 'clean')
    }
    'snapshot' {
        Invoke-Vagrant -Arguments @('snapshot', 'save', '-f', 'clean')
    }
    'status' {
        Invoke-Vagrant -Arguments @('status')
        $state = Join-Path $PSScriptRoot '.lab\attacker-vm.json'
        if (Test-Path $state) {
            $vm = Get-Content $state -Raw | ConvertFrom-Json
            Write-Host ("Attacker VM: {0} (NIC{1}, {2})" -f $vm.name, $vm.nic, $vm.ip)
        }
        else {
            Write-Host 'Attacker VM: none selected (host mode or not set up yet)'
        }
    }
    'destroy' {
        Invoke-Vagrant -Arguments @('destroy', '-f')
        $state = Join-Path $PSScriptRoot '.lab\attacker-vm.json'
        Remove-Item -LiteralPath $state -Force -ErrorAction SilentlyContinue
        Write-Host 'Attacker VM state removed; any NIC attached by the selector is left in place.'
    }
    'capture' {
        Write-Host 'capture is not implemented in the esc01 scaffold yet' -ForegroundColor Yellow
        exit 2
    }
    default {
        Write-Host 'usage: .\lab.ps1 {up [-WithRoot] [-AttackerOnHost]|verify [-InVm]|reset|snapshot|status|destroy|capture}'
        exit 2
    }
}
