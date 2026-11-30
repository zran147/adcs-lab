# Optional VirtualBox attacker-VM selection for Windows hosts.
#
# This does not run commands inside the VM. It attaches a spare NIC to the
# lab host-only network and records the choice in .lab\attacker-vm.json.

Set-StrictMode -Version Latest

function Get-VBoxVmList {
    $out = & VBoxManage list vms 2>$null
    if ($LASTEXITCODE -ne 0) { throw "VBoxManage list vms failed" }

    foreach ($line in $out) {
        if ($line -match '^"(?<name>.+)" \{(?<uuid>[^}]+)\}$') {
            [pscustomobject]@{
                Name = $Matches['name']
                Uuid = $Matches['uuid']
            }
        }
    }
}

function Get-LabHostOnlyAdapter {
    param([string] $LabIp = '10.213.1.1')

    $out = & VBoxManage list hostonlyifs 2>$null
    if ($LASTEXITCODE -ne 0) { throw "VBoxManage list hostonlyifs failed" }

    $blocks = ($out -join "`n") -split "\r?\n\r?\n"
    foreach ($block in $blocks) {
        $name = [regex]::Match($block, '(?m)^Name:\s+(.+)$').Groups[1].Value.Trim()
        $ip = [regex]::Match($block, '(?m)^IPAddress:\s+(.+)$').Groups[1].Value.Trim()
        if ($name -and $ip -eq $LabIp) {
            return [pscustomobject]@{ Name = $name; IPAddress = $ip }
        }
    }
    return $null
}

function Select-LabAttackerVm {
    [CmdletBinding()]
    param(
        [string] $LabIp = '10.213.1.1',
        [string] $AttackerIp = '10.213.1.50'
    )

    $vms = @(Get-VBoxVmList | Where-Object { $_.Name -notlike 'adcs-*' })
    if ($vms.Count -eq 0) {
        Write-Host 'No non-lab VirtualBox VMs found. Continuing with the host as attacker.' -ForegroundColor Yellow
        return $null
    }

    Write-Host ''
    Write-Host 'Select an attacker VM:' -ForegroundColor Cyan
    Write-Host '  0) Host (default; Certipy on Windows)'
    for ($i = 0; $i -lt $vms.Count; $i++) {
        Write-Host ("  {0}) {1}" -f ($i + 1), $vms[$i].Name)
    }

    $answer = Read-Host 'Choice [0]'
    if ([string]::IsNullOrWhiteSpace($answer) -or $answer -eq '0') {
        Write-Host 'Using the host as attacker.' -ForegroundColor Green
        return $null
    }

    $index = 0
    if (-not [int]::TryParse($answer, [ref]$index) -or $index -lt 1 -or $index -gt $vms.Count) {
        throw "Invalid selection: $answer"
    }
    $vm = $vms[$index - 1]

    $info = (& VBoxManage showvminfo $vm.Name --machinereadable 2>$null) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect VM '$($vm.Name)'" }
    if ($info -notmatch 'VMState="poweroff"') {
        throw "VM '$($vm.Name)' must be powered off before attaching the lab NIC"
    }

    $adapter = Get-LabHostOnlyAdapter -LabIp $LabIp
    if (-not $adapter) {
        throw "No VirtualBox host-only adapter with IP $LabIp. Run '.\lab.ps1 up' first."
    }

    # Reuse an existing lab adapter if this VM already has one.
    $slot = $null
    for ($n = 1; $n -le 4; $n++) {
        if ($info -match "nic$n=`"hostonly`"" -and
            $info -match "hostonlyadapter$n=`"$([regex]::Escape($adapter.Name))`"") {
            $slot = $n
            break
        }
    }

    if (-not $slot) {
        for ($n = 1; $n -le 4; $n++) {
            if ($info -match "nic$n=`"none`"" -or $info -notmatch "nic$n=") {
                $slot = $n
                break
            }
        }
    }

    if (-not $slot) {
        throw "VM '$($vm.Name)' has no free NIC slot; all four adapters are in use"
    }

    & VBoxManage modifyvm $vm.Name "--nic$slot" hostonly "--hostonlyadapter$slot" $adapter.Name | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Failed to attach NIC$slot of '$($vm.Name)' to '$($adapter.Name)'" }

    $stateDir = Join-Path (Get-Location) '.lab'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    [pscustomobject]@{
        name    = $vm.Name
        nic     = $slot
        adapter = $adapter.Name
        ip      = $AttackerIp
    } | ConvertTo-Json | Set-Content -Path (Join-Path $stateDir 'attacker-vm.json') -Encoding UTF8

    Write-Host ''
    Write-Host "Attacker VM '$($vm.Name)' attached on NIC$slot." -ForegroundColor Green
    Write-Host "Inside it, set $AttackerIp/24 (DNS 10.213.1.10), install Certipy, and run the lab commands." -ForegroundColor Yellow
    Write-Host "For ESC8/ESC11, run impacket-smbserver on $AttackerIp; this avoids the Windows 445 conflict." -ForegroundColor Yellow
    return [pscustomobject]@{ Name = $vm.Name; Nic = $slot; Ip = $AttackerIp }
}
