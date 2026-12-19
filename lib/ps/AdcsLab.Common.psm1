# Shared helpers for ADCS labs.
# PowerShell 5.1 compatible; no ternary operator or ConvertFrom-Yaml.

Set-StrictMode -Version Latest

# AD cmdlets must target the DC explicitly. Multi-homed VMs can otherwise
# resolve the DC's NAT address and fail to reach AD Web Services.
$script:LabDcServer = '10.213.1.10'

function Set-LabDcServer {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Server)
    $script:LabDcServer = $Server
}

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    Write-Host "[adcs-lab] $Message"
}

function Wait-LabHealthy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Domain,
        [Parameter(Mandatory)][string] $DcIp,
        [int] $TimeoutSeconds = 900
    )

    Write-LabLog "waiting for $Domain at $DcIp"
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $dns = Resolve-DnsName -Name $Domain -Server $DcIp -Type A -ErrorAction Stop
            $ldap = Test-NetConnection -ComputerName $DcIp -Port 389 -InformationLevel Quiet -WarningAction SilentlyContinue
            if ($dns -and $ldap) {
                Write-LabLog "AD is reachable"
                return
            }
        }
        catch {
            # DC/DNS still starting.
        }
        Start-Sleep -Seconds 10
    }
    throw "AD did not become healthy within $TimeoutSeconds seconds ($Domain / $DcIp)"
}

function New-LabUser {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $Password,
        [string] $Domain = $env:USERDNSDOMAIN,
        [string[]] $Groups = @(),
        [string] $Ou
    )

    $existing = Get-ADUser -Filter "sAMAccountName -eq '$Name'" -ErrorAction SilentlyContinue
    if (-not $existing) {
        Write-LabLog "creating user $Name"
        $params = @{
            Name                  = $Name
            SamAccountName        = $Name
            UserPrincipalName     = "$Name@$Domain"
            AccountPassword       = (ConvertTo-SecureString $Password -AsPlainText -Force)
            Enabled               = $true
            PasswordNeverExpires  = $true
            ChangePasswordAtLogon = $false
        }
        if ($Ou) { $params.Path = $Ou }
        New-ADUser @params
    }

    foreach ($group in $Groups) {
        try {
            Add-ADGroupMember -Identity $group -Members $Name -ErrorAction Stop
            Write-LabLog "added $Name to $group"
        }
        catch {
            # Already a member is fine.
        }
    }
}

function New-LabGroup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Name,
        [string] $Ou
    )
    if (-not (Get-ADGroup -Filter "sAMAccountName -eq '$Name'" -ErrorAction SilentlyContinue)) {
        $params = @{ Name = $Name; SamAccountName = $Name; GroupScope = 'Global'; GroupCategory = 'Security' }
        if ($Ou) { $params.Path = $Ou }
        New-ADGroup @params
    }
}

function Set-LabRegistry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)] $Value,
        [ValidateSet('DWord', 'QWord', 'String', 'ExpandString', 'MultiString', 'Binary')]
        [string] $Type = 'DWord',
        [string[]] $RestartService = @()
    )

    if (-not (Test-Path $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    Write-LabLog "set $Path\$Name"

    foreach ($service in $RestartService) {
        Restart-Service -Name $service -Force -ErrorAction SilentlyContinue
    }
}

function Get-LabTemplateDn {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Name)

    $config = (Get-ADRootDSE -Server $script:LabDcServer).configurationNamingContext
    $base = "CN=Certificate Templates,CN=Public Key Services,CN=Services,$config"
    $template = Get-ADObject -Server $script:LabDcServer -SearchBase $base -Filter "name -eq '$Name'" -ErrorAction Stop
    if (-not $template) {
        throw "Certificate template '$Name' was not found"
    }
    $template.DistinguishedName
}

function Set-LabTemplate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][hashtable] $Properties
    )
    $dn = Get-LabTemplateDn -Name $Name
    Write-LabLog "updating template $Name"
    Set-ADObject -Server $script:LabDcServer -Identity $dn -Replace $Properties
}

function Publish-LabTemplate {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Name)

    $published = Get-CATemplate | Where-Object { $_.Name -eq $Name }
    if (-not $published) {
        Write-LabLog "publishing template $Name"
        Add-CATemplate -Name $Name -Force
    }
}

function Grant-LabAce {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Target,
        [Parameter(Mandatory)][string] $Principal,
        [Parameter(Mandatory)][string] $Rights
    )
    # Placeholder for ESC4/ESC5 seeds. Use dsacls/ADSI once those labs land.
    throw "Grant-LabAce is not implemented yet (target=$Target principal=$Principal rights=$Rights)"
}

function Invoke-LabAsDomainAdmin {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $ScriptPath,
        [string] $User = 'CORP\adcsadmin',
        [string] $Password = 'Passw0rd!',
        [int] $TimeoutSeconds = 1800
    )

    $taskName = "adcs-$Name"
    $status = "C:\Windows\Temp\$Name.status"
    $log = "C:\Windows\Temp\$Name.log"
    Remove-Item -LiteralPath $status, $log -Force -ErrorAction SilentlyContinue

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument ("-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`"")
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Hours 1)
    Register-ScheduledTask -TaskName $taskName -Action $action -Settings $settings `
        -User $User -Password $Password -RunLevel Highest -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while (-not (Test-Path -LiteralPath $status) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
    }

    $info = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue

    if (-not (Test-Path -LiteralPath $status)) {
        if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 120 | Write-Host }
        $code = if ($info) { $info.LastTaskResult } else { 'unknown' }
        throw "domain-admin task '$Name' timed out (last result $code)"
    }

    $result = Get-Content -LiteralPath $status -Raw
    if ($result -notmatch '^OK') {
        if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 120 | Write-Host }
        throw "domain-admin task '$Name' failed: $result"
    }

    Write-LabLog "domain-admin task '$Name' completed"
}

function Write-LabSeedMarker {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int] $Esc,
        [Parameter(Mandatory)][string] $Variant,
        [hashtable] $Details = @{}
    )

    $dir = 'C:\ProgramData\adcs-lab'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $data = [ordered]@{
        esc       = $Esc
        variant   = $Variant
        timestamp = (Get-Date).ToString('o')
        computer  = $env:COMPUTERNAME
        details   = $Details
    }
    $data | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path $dir 'seed.json') -Encoding UTF8
    Write-LabLog "wrote seed marker for ESC$Esc ($Variant)"
}

Export-ModuleMember -Function *
