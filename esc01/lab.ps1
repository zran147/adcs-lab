# Windows wrapper for the ESC1 lab.
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'verify', 'reset', 'snapshot', 'status', 'destroy', 'capture')]
    [string] $Command,

    [switch] $WithRoot,

    [switch] $AttackerVm,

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

switch ($Command) {
    'up' {
        Invoke-Vagrant -Arguments @('up', 'root')
        Invoke-Vagrant -Arguments @('up', 'dc')
        Invoke-Vagrant -Arguments @('up', 'ca')
        Invoke-Vagrant -Arguments @('up', 'ws')
        if (-not $WithRoot) { Invoke-Vagrant -Arguments @('halt', 'root') }
        Invoke-Vagrant -Arguments @('snapshot', 'save', '-f', 'clean')

        if ($AttackerVm) {
            . (Join-Path $PSScriptRoot '..\lib\windows\AttackerVm.ps1')
            $null = Select-LabAttackerVm
        }
    }
    'verify' {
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
    }
    'destroy' {
        Invoke-Vagrant -Arguments @('destroy', '-f')
    }
    'capture' {
        Write-Host 'capture is not implemented in the esc01 scaffold yet' -ForegroundColor Yellow
        exit 2
    }
    default {
        Write-Host 'usage: .\lab.ps1 {up [-WithRoot] [-AttackerVm]|verify|reset|snapshot|status|destroy|capture}'
        exit 2
    }
}
