# Shared helpers for ADCS labs.
# PowerShell 5.1 compatible; no ternary operator or ConvertFrom-Yaml.

Set-StrictMode -Version Latest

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

    $config = (Get-ADRootDSE).configurationNamingContext
    $base = "CN=Certificate Templates,CN=Public Key Services,CN=Services,$config"
    $template = Get-ADObject -SearchBase $base -Filter "name -eq '$Name'" -ErrorAction Stop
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
    Set-ADObject -Identity $dn -Replace $Properties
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
