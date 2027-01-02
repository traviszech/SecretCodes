# Verify the embedded Windows PowerShell payload and wireless selection logic.
# No ADB executable or Android device is required.
$ErrorActionPreference = 'Stop'
$batchPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'secretCodes.bat'
$source = [IO.File]::ReadAllText($batchPath)
$marker = '# SECRET_CODES_POWERSHELL'
$start = $source.LastIndexOf($marker, [StringComparison]::Ordinal)
if ($start -lt 0) { throw 'Missing embedded PowerShell payload.' }
$payload = $source.Substring($start + $marker.Length)
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput(
    $payload, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    throw ($parseErrors | ForEach-Object { $_.Message } | Out-String)
}
$definitions = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
}, $false)
foreach ($definition in $definitions) {
    . ([ScriptBlock]::Create($definition.Extent.Text))
}

# Replace ADB with a mock for the mDNS lookup only.
$script:mockServices = @()
function Invoke-Adb {
    param([string[]]$Arguments)
    if (($Arguments -join ' ') -ne 'mdns services') {
        throw "Unexpected mocked ADB command: $Arguments"
    }
    [pscustomobject]@{ ExitCode = 0; Lines = $script:mockServices }
}

function Assert-Selection {
    param([string]$Name, [string[]]$Lines, [string[]]$Aliases = @(),
          [string[]]$Services = @(), [string[]]$Expected = @(), [switch]$Usb)
    $script:mockServices = $Services
    $online = @(Get-OnlineDevices -Lines $Lines)
    $actual = if ($Usb) { $online } else {
        @(Find-WirelessDevices -Online $online -EndpointAliases $Aliases)
    }
    if (($actual -join '|') -cne ($Expected -join '|')) {
        throw "$Name failed. Expected [$($Expected -join ', ')], got [$($actual -join ', ')]."
    }
    Write-Host "PASS: $Name"
}

$usb = 'ABC123 device product:test'
$ip = '192.168.1.50:37123'
$wifi = "$ip device product:test"
$other = '192.168.1.51:37123 device'
$mdns = 'adb-ABC123-xyz._adb-tls-connect._tcp.'
$mdnsLine = "$mdns device"
$service = "adb-ABC123-xyz _adb-tls-connect._tcp. $ip"

Assert-Selection -Name 'USB default' -Lines @($usb) -Expected @('ABC123') -Usb
Assert-Selection -Name 'USB ignored in wireless mode' -Lines @($usb)
Assert-Selection -Name 'Legacy wireless serial' -Lines @($usb, $wifi) -Expected @($ip)
Assert-Selection -Name 'Automatic mDNS serial' -Lines @($usb, $mdnsLine) -Expected @($mdns)
Assert-Selection -Name 'Explicit endpoint resolved via mDNS' -Lines @($mdnsLine, $other) -Aliases @($ip) -Services @($service) -Expected @($mdns)
Assert-Selection -Name 'Reject unrelated mDNS endpoint' -Lines @($mdnsLine, $other) -Aliases @($ip) -Services @($service.Replace($ip, '192.168.1.52:37123'))
Assert-Selection -Name 'Prefer direct transport' -Lines @($wifi, $mdnsLine) -Aliases @($ip) -Services @($service) -Expected @($ip)
Assert-Selection -Name 'Reject unrelated direct transport' -Lines @($other) -Aliases @($ip)
Assert-Selection -Name 'Reject unauthorized and offline' -Lines @("$ip offline", "$ip unauthorized") -Aliases @($ip)
Assert-Selection -Name 'Canonical ADB connection alias' -Lines @($wifi) -Aliases @('phone.local:37123', $ip) -Expected @($ip)
Assert-Selection -Name 'Normalize IPv6' -Lines @('[fd00::1]:5555 device') -Aliases @('[FD00:0000:0000:0000:0000:0000:0000:0001]:5555') -Expected @('[fd00::1]:5555')
Assert-Selection -Name 'Report multiple candidates' -Lines @($wifi, $other) -Expected @($ip, '192.168.1.51:37123')
Assert-Selection -Name 'mDNS without separator dot' -Lines @('adb-ABC123-xyz_adb-tls-connect._tcp device') -Expected @('adb-ABC123-xyz_adb-tls-connect._tcp')
Assert-Selection -Name 'mDNS local suffix' -Lines @('adb-ABC123-xyz._adb-tls-connect._tcp.local. device') -Aliases @($ip) -Services @($service) -Expected @('adb-ABC123-xyz._adb-tls-connect._tcp.local.')
Write-Host 'All Windows wireless selection tests passed.'
