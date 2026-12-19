# Run attack/verify.sh inside the selected VirtualBox attacker VM.
#
# Requirements:
#   - the guest is Linux, has bash + certipy on PATH, and Guest Additions
#   - .lab/attacker-vm.json exists (created by the default 'lab.ps1 up' prompt)
#
# Cleanup contract:
#   - host: nothing is written to disk. The verifier is base64-encoded in memory
#     and decoded inside the guest; no host temp copy exists.
#   - guest: a unique /tmp/adcs-verify.<guid> directory is removed in finally.
#     Leftovers from an interrupted run older than 60 minutes are swept at start.
#   - verify.sh runs in its own prefixed mktemp directory and removes it via trap.

Set-StrictMode -Version Latest

function Get-LabAttackerVmState {
    param([Parameter(Mandatory = $true)][string] $LabRoot)

    $path = Join-Path $LabRoot '.lab\attacker-vm.json'
    if (-not (Test-Path -LiteralPath $path)) {
        throw "No attacker VM is selected. Run '.\lab.ps1 up' and choose a VM first."
    }
    Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
}

function Get-VBoxVmState {
    param([Parameter(Mandatory = $true)][string] $Name)

    $info = (& VBoxManage showvminfo $Name --machinereadable 2>$null) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect VM '$Name'." }
    $match = [regex]::Match($info, 'VMState="([^"]+)"')
    if (-not $match.Success) { throw "Could not read the state of VM '$Name'." }
    $match.Groups[1].Value
}

function Resolve-LabGuestCredential {
    param([string] $User, [string] $Password)

    if (-not $User) {
        if ($env:ADCS_GUEST_USER) {
            $User = $env:ADCS_GUEST_USER
        }
        else {
            $cred = Get-Credential -Message 'Credentials for the selected attacker VM (Guest Additions user)'
            if (-not $cred) { throw 'Guest credential prompt was cancelled.' }
            $User = $cred.UserName
            $Password = $cred.GetNetworkCredential().Password
        }
    }

    if (-not $Password) {
        if ($env:ADCS_GUEST_PASSWORD) {
            $Password = $env:ADCS_GUEST_PASSWORD
        }
        else {
            $secure = Read-Host -AsSecureString "Password for $User"
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
            try { $Password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
    }

    [pscustomobject]@{ User = $User; Password = $Password }
}

function ConvertTo-ShellSingleQuoted {
    param([string] $Value)

    "'" + $Value.Replace("'", "'\''") + "'"
}

function Invoke-LabGuestBash {
    param(
        [Parameter(Mandatory = $true)][string] $Vm,
        [Parameter(Mandatory = $true)][string] $User,
        [Parameter(Mandatory = $true)][string] $Password,
        [Parameter(Mandatory = $true)][string] $Command,
        [switch] $Quiet
    )

    $cmdArgs = @(
        'guestcontrol', $Vm, 'run',
        '--exe', '/bin/bash',
        '--username', $User,
        '--password', $Password,
        '--timeout', '600000',
        '--wait-exit', '--wait-stdout', '--wait-stderr',
        '--', '-lc', $Command
    )

    if ($Quiet) {
        & VBoxManage @cmdArgs *> $null
    }
    else {
        & VBoxManage @cmdArgs 2>&1 | Out-Host
    }

    return $LASTEXITCODE
}

function Invoke-LabVerifyInVm {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $LabRoot,
        [string] $GuestUser,
        [string] $GuestPassword
    )

    $state = Get-LabAttackerVmState -LabRoot $LabRoot
    $vm = [string] $state.name
    if (-not $vm) { throw "'.lab\attacker-vm.json' has no VM name." }

    $cred = Resolve-LabGuestCredential -User $GuestUser -Password $GuestPassword

    $startedVm = $false
    $vmState = Get-VBoxVmState -Name $vm
    if ($vmState -ne 'running') {
        Write-Host "[invm] starting '$vm' headless..." -ForegroundColor Cyan
        & VBoxManage startvm $vm --type headless | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Could not start VM '$vm'." }
        $startedVm = $true

        $deadline = (Get-Date).AddMinutes(5)
        do {
            Start-Sleep -Seconds 3
            $vmState = Get-VBoxVmState -Name $vm
        } while ($vmState -ne 'running' -and (Get-Date) -lt $deadline)
        if ($vmState -ne 'running') { throw "VM '$vm' did not reach the running state." }
    }

    # Wait for Guest Additions, bash, and certipy. This retries while the guest
    # is still booting after a headless start.
    Write-Host "[invm] waiting for Guest Additions and certipy in '$vm'..." -ForegroundColor Cyan
    $guestReady = $false
    $deadline = (Get-Date).AddMinutes(5)
    do {
        $code = Invoke-LabGuestBash -Vm $vm -User $cred.User -Password $cred.Password `
            -Command 'command -v bash >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1 && command -v certipy >/dev/null 2>&1' -Quiet
        if ($code -eq 0) { $guestReady = $true; break }
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $deadline)

    if (-not $guestReady) {
        if ($startedVm) {
            Write-Host "[invm] '$vm' was powered on for this run and is left running." -ForegroundColor DarkGray
        }
        throw "Attacker VM '$vm' is not ready: Guest Additions plus a Linux guest with bash, base64, and certipy on PATH are required."
    }

    # Sweep leftovers from an interrupted run. One-hour age keeps a concurrent
    # verifier (not supported, but possible) safe.
    $null = Invoke-LabGuestBash -Vm $vm -User $cred.User -Password $cred.Password `
        -Command "find /tmp -maxdepth 1 -type d -name 'adcs-verify.*' -mmin +60 -exec rm -rf {} + 2>/dev/null; true" -Quiet

    $verifyScript = Join-Path $LabRoot 'attack\verify.sh'
    if (-not (Test-Path -LiteralPath $verifyScript)) { throw "Missing $verifyScript." }

    # A Windows checkout may have CRLF; bash cannot run that. Normalise in
    # memory, then base64 so the guest command line never needs quoting.
    $text = [System.IO.File]::ReadAllText($verifyScript).Replace("`r`n", "`n").Replace("`r", "`n")
    $payload = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($text))

    $remoteDir = '/tmp/adcs-verify.' + [guid]::NewGuid().ToString('N')
    $qDir = ConvertTo-ShellSingleQuoted $remoteDir
    $qScript = ConvertTo-ShellSingleQuoted ($remoteDir + '/verify.sh')

    $created = $false
    try {
        $decode = "mkdir -p $qDir && printf '%s' '$payload' | base64 -d > $qScript && chmod 700 $qScript"
        $code = Invoke-LabGuestBash -Vm $vm -User $cred.User -Password $cred.Password -Command $decode -Quiet
        if ($code -ne 0) { throw "Could not stage the verifier in '$vm'." }
        $created = $true

        $domain = if ($env:LAB_DOMAIN) { $env:LAB_DOMAIN } else { 'corp.test' }
        $dcIp = if ($env:LAB_DC_IP) { $env:LAB_DC_IP } else { '10.213.1.10' }
        $caIp = if ($env:LAB_CA_IP) { $env:LAB_CA_IP } else { '10.213.1.11' }
        $template = if ($env:LAB_TEMPLATE) { $env:LAB_TEMPLATE } else { 'User' }
        $caName = if ($env:LAB_CA_NAME) { $env:LAB_CA_NAME } else { 'CORP-CA' }

        $exports = @(
            "DOMAIN=$(ConvertTo-ShellSingleQuoted $domain)",
            "DC_IP=$(ConvertTo-ShellSingleQuoted $dcIp)",
            "CA_IP=$(ConvertTo-ShellSingleQuoted $caIp)",
            "CA_NAME=$(ConvertTo-ShellSingleQuoted $caName)",
            "TEMPLATE=$(ConvertTo-ShellSingleQuoted $template)"
        )
        if ($env:LAB_PASSWORD) {
            $exports += "LAB_PASSWORD=$(ConvertTo-ShellSingleQuoted $env:LAB_PASSWORD)"
        }

        $command = ($exports -join ' ') + ' bash ' + $qScript
        Write-Host "[invm] running the verifier inside '$vm'..." -ForegroundColor Cyan
        $result = Invoke-LabGuestBash -Vm $vm -User $cred.User -Password $cred.Password -Command $command

        if ($result -eq 0) {
            Write-Host '[invm] success.' -ForegroundColor Green
        }
        else {
            Write-Host "[invm] verifier exited with $result." -ForegroundColor Yellow
        }
        return $result
    }
    finally {
        if ($created) {
            try {
                $clean = Invoke-LabGuestBash -Vm $vm -User $cred.User -Password $cred.Password `
                    -Command "rm -rf $qDir && test ! -e $qDir" -Quiet
                if ($clean -ne 0) {
                    Write-Warning "Could not remove $remoteDir from '$vm'; it will be swept on the next run after one hour."
                }
            }
            catch {
                Write-Warning "Cleanup of $remoteDir failed: $($_.Exception.Message)"
            }
        }

        if ($startedVm) {
            Write-Host "[invm] '$vm' was powered on for this run and is left running." -ForegroundColor DarkGray
        }
    }
}
