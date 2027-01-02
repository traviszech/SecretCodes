@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Android Secret Dialer Code Extraction Tool - Windows edition
rem The PowerShell payload below uses the Windows built-in PowerShell 5.1.

set "SC_SELF=%~f0"
set "SC_MODE=text"
set "SC_QUIET=0"
set "SC_WIRELESS=0"
set "SC_ENDPOINT="

:parse
if "%~1"=="" goto run
if /i "%~1"=="--csv" goto csv
if /i "%~1"=="--json" goto json
if /i "%~1"=="--quiet" goto quiet
if /i "%~1"=="-wireless" goto wireless
if /i "%~1"=="--wireless" goto wireless
if /i "%~1"=="--help" goto help
if /i "%~1"=="/?" goto help
>&2 echo Unknown option. Use --help for usage information.
exit /b 1

:csv
set "SC_MODE=csv"
shift
goto parse

:json
set "SC_MODE=json"
shift
goto parse

:quiet
set "SC_QUIET=1"
shift
goto parse

:wireless
set "SC_WIRELESS=1"
shift
if "%~1"=="" goto run
set "SC_NEXT=%~1"
if "%SC_NEXT:~0,1%"=="-" goto parse
if "%SC_NEXT%"=="/?" goto parse
set "SC_ENDPOINT=%SC_NEXT%"
shift
goto parse

:help
echo Android Secret Dialer Code Extraction Tool - Windows
echo.
echo Usage: secretCodes.bat [OPTIONS]
echo   --csv         Export results to CSV
echo   --json        Export results to JSON
echo   --quiet       Suppress console output (errors still shown)
echo   -wireless, --wireless [HOST:PORT]
echo                 Use an authorized wireless ADB device
echo                 Optionally connect to a specific host and port
echo   --help, /?    Show this help menu and exit
echo.
echo Examples:
echo   secretCodes.bat
echo   secretCodes.bat -wireless
echo   secretCodes.bat -wireless 192.168.1.50:37123 --json --quiet
exit /b 0

:run
if not exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
    >&2 echo Windows PowerShell 5.1 is required.
    exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -Command "$source = [IO.File]::ReadAllText($env:SC_SELF); $marker = '# SECRET_CODES_POWERSHELL'; $start = $source.LastIndexOf($marker, [StringComparison]::Ordinal); & ([ScriptBlock]::Create($source.Substring($start + $marker.Length))); exit $LASTEXITCODE"
exit /b %ERRORLEVEL%

# SECRET_CODES_POWERSHELL
$ErrorActionPreference = 'Stop'

# Capture ADB's status and output without interpreting device-provided text as code.
function Invoke-Adb {
    param([string[]]$Arguments)
    # Windows PowerShell 5.1 represents redirected native stderr as error records.
    $ErrorActionPreference = 'Continue'
    $output = @(& $script:adbPath @Arguments 2>&1)
    $status = $LASTEXITCODE
    [pscustomobject]@{
        ExitCode = $status
        Lines = @($output | ForEach-Object { [string]$_ })
    }
}

function Invoke-TargetAdb {
    param([string[]]$Arguments)
    Invoke-Adb -Arguments (@('-s', $script:serial) + $Arguments)
}

# Normalize equivalent IP/port spellings without resolving unknown hostnames.
function Get-EndpointKey {
    param([string]$Value)
    if ($Value -notmatch '^(?:\[(?<address>[^\]]+)\]|(?<address>[^:]+)):(?<port>[0-9]{1,5})$') {
        return
    }
    $hostText = $Matches['address']
    $portNumber = [int]$Matches['port']
    if ($portNumber -lt 1 -or $portNumber -gt 65535) { return }
    $ip = $null
    if ([System.Net.IPAddress]::TryParse($hostText, [ref]$ip)) {
        $hostText = $ip.ToString()
    }
    '{0}:{1}' -f $hostText.TrimEnd('.').ToLowerInvariant(), $portNumber
}

function Get-MdnsSerialKey {
    param([string]$Value)
    ($Value -replace '\.local\.?$', '').TrimEnd('.').ToLowerInvariant()
}

function Get-OnlineDevices {
    param([string[]]$Lines)
    foreach ($line in $Lines) {
        if ($line -cmatch '^([^\s]+)\s+device(?:\s|$)') {
            $Matches[1]
        }
    }
}

function Find-WirelessDevices {
    param([string[]]$Online, [string[]]$EndpointAliases)
    if (-not $EndpointAliases.Count) {
        # Both traditional host:port and TLS/mDNS serials are wireless.
        $Online | Where-Object { $_ -match '(?::[0-9]+|_adb-tls-connect\._tcp(?:\.local)?\.?)$' }
        return
    }

    $endpointKeys = @($EndpointAliases | ForEach-Object { Get-EndpointKey $_ })
    $direct = @(
        foreach ($candidate in $Online) {
            $key = Get-EndpointKey $candidate
            if ($EndpointAliases -contains $candidate -or ($key -and $endpointKeys -contains $key)) {
                $candidate
            }
        }
    )
    if ($direct.Count) {
        $direct
        return
    }

    # An already-connected Android 11+ device may be listed by mDNS service
    # rather than by IP:port. Only use a service mapped to the requested endpoint.
    $services = Invoke-Adb -Arguments @('mdns', 'services')
    if ($services.ExitCode -ne 0) { return }
    $serviceKeys = @(
        foreach ($line in $services.Lines) {
            if ($line -match '^\s*(?<instance>\S+)\s+(?<type>_adb-tls-connect\._tcp\.?)\s+(?<address>\S+)\s*$') {
                $instance = $Matches['instance']
                $serviceType = $Matches['type']
                $serviceAddress = $Matches['address']
                $serviceEndpointKey = Get-EndpointKey $serviceAddress
                if ($serviceEndpointKey -and $endpointKeys -contains $serviceEndpointKey) {
                    Get-MdnsSerialKey ($instance.TrimEnd('.') + '.' + $serviceType)
                }
            }
        }
    )
    foreach ($candidate in $Online) {
        if ($serviceKeys -contains (Get-MdnsSerialKey $candidate)) { $candidate }
    }
}

function Get-RequiredAdbOutput {
    param([string[]]$Arguments, [string]$Description)
    $response = Invoke-TargetAdb -Arguments $Arguments
    if ($response.ExitCode -ne 0) {
        throw "$Description failed: $($response.Lines -join ' ')"
    }
    $response.Lines
}

try {
    $mode = $env:SC_MODE
    $quiet = $env:SC_QUIET -eq '1'
    $wireless = $env:SC_WIRELESS -eq '1'
    $endpoint = $env:SC_ENDPOINT

    # Prefer the explicitly chosen Platform-Tools folder (script directory or
    # working directory), so an older PATH installation cannot take precedence.
    $script:adbPath = $null
    foreach ($folder in @((Split-Path -Parent $env:SC_SELF), (Get-Location).Path)) {
        $localAdb = Join-Path $folder 'adb.exe'
        if (Test-Path -LiteralPath $localAdb -PathType Leaf) {
            $script:adbPath = $localAdb
            break
        }
    }
    if (-not $script:adbPath) {
        $adbCommand = Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $adbCommand) {
            throw 'ADB not found. Add Android SDK Platform-Tools to PATH or place this BAT beside adb.exe.'
        }
        $script:adbPath = $adbCommand.Source
    }

    $connectResponse = $null
    $endpointAliases = @()
    if ($endpoint) {
        if ($endpoint -notmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.-]*|\[[A-Za-z0-9:.%_-]+\]):([0-9]{1,5})$') {
            throw 'Invalid wireless endpoint. Use HOST:PORT (or [IPv6]:PORT).'
        }
        $port = [int]($endpoint.Substring($endpoint.LastIndexOf(':') + 1))
        if ($port -lt 1 -or $port -gt 65535) {
            throw 'Invalid wireless port. Use a port from 1 through 65535.'
        }
        $connectResponse = Invoke-Adb -Arguments @('connect', $endpoint)
        # ADB can return success before the transport is online or normalize
        # the endpoint in its "connected to" response. Inspect the device list
        # before deciding whether the connection succeeded.
        $endpointAliases = @($endpoint)
        foreach ($line in $connectResponse.Lines) {
            if ($line -match '^\s*(?:already\s+)?connected to\s+(\S+)\s*$') {
                $endpointAliases += $Matches[1]
            }
        }
    }

    # Give a wireless transport time to change from offline to authorized.
    # Never fall back to an unrelated device when an endpoint was requested.
    $attempts = if ($wireless) { 6 } else { 1 }
    for ($attempt = 1; $attempt -le $attempts; $attempt++) {
        $deviceList = Invoke-Adb -Arguments @('devices', '-l')
        if ($deviceList.ExitCode -ne 0) {
            throw "Unable to list ADB devices: $($deviceList.Lines -join ' ')"
        }
        $online = @(Get-OnlineDevices -Lines $deviceList.Lines)
        if ($wireless) {
            $devices = @(Find-WirelessDevices -Online $online -EndpointAliases $endpointAliases)
        } else {
            $devices = $online
        }
        if ($devices.Count -gt 0 -or $attempt -eq $attempts) { break }
        Start-Sleep -Seconds 1
    }

    if ($devices.Count -ne 1) {
        $details = "ADB executable: $script:adbPath" + [Environment]::NewLine +
            ($deviceList.Lines -join [Environment]::NewLine)
        if ($wireless) {
            $message = "Expected exactly one authorized wireless ADB device, found: $($devices.Count)."
            if ($connectResponse) { $message += " adb connect: $($connectResponse.Lines -join ' ')" }
            throw ($message + [Environment]::NewLine +
                'Enable Wireless debugging, pair if required, and use the connection port (not the pairing port).' +
                [Environment]::NewLine + $details)
        }
        throw ("Expected exactly one connected device, found: $($devices.Count)." +
            [Environment]::NewLine + $details)
    }

    $script:serial = $devices[0]
    $state = Invoke-TargetAdb -Arguments @('get-state')
    if ($state.ExitCode -ne 0 -or $state.Lines -notcontains 'device') {
        throw "Selected ADB device $script:serial is not ready: $($state.Lines -join ' ')"
    }
    $manufacturer = (Get-RequiredAdbOutput -Arguments @('shell', 'getprop', 'ro.product.manufacturer') -Description 'Manufacturer query') -join "`n"
    $model = (Get-RequiredAdbOutput -Arguments @('shell', 'getprop', 'ro.product.model') -Description 'Model query') -join "`n"
    $osVersion = (Get-RequiredAdbOutput -Arguments @('shell', 'getprop', 'ro.build.version.release') -Description 'Android version query') -join "`n"
    $timestamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
    $extension = if ($mode -eq 'text') { 'txt' } else { $mode }
    $outputFile = "Secret_Codes_$timestamp.$extension"
    $outputPath = Join-Path (Get-Location).Path $outputFile

    if (-not $quiet) {
        Write-Host ('=' * 60)
        Write-Host '      ANDROID SECRET DIALER CODE EXTRACTION TOOL' -ForegroundColor Cyan
        Write-Host ('=' * 60)
        Write-Host " Manufacturer: $manufacturer"
        Write-Host " Model:        $model"
        Write-Host " OS Version:   $osVersion"
        Write-Host " ADB Device:   $script:serial"
        Write-Host " ADB Path:     $script:adbPath"
        Write-Host " Output File:  $outputFile"
        Write-Host " Mode:         $mode"
        Write-Host ('=' * 60)
        Write-Host 'Extracting Android secret dialer codes...'
    }

    # Preserve the shell script's system-package query and authority filtering.
    $packageLines = Get-RequiredAdbOutput -Arguments @('shell', 'pm', 'list', 'packages', '-s', '-f') -Description 'System package listing'
    $results = New-Object 'System.Collections.Generic.List[object]'
    $textLines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $packageLines) {
        if ($line -cmatch '^package:.*=([A-Za-z0-9_.]+)\s*$') {
            $pkg = $Matches[1]
        } else {
            continue
        }
        if (-not $quiet) { Write-Host $pkg }
        if ($mode -eq 'text') { $textLines.Add($pkg) }

        $dump = Invoke-TargetAdb -Arguments @('shell', 'pm', 'dump', $pkg)
        if ($dump.ExitCode -ne 0) {
            # A failed package dump is skippable, but a lost device connection is not.
            $state = Invoke-TargetAdb -Arguments @('get-state')
            if ($state.ExitCode -ne 0 -or $state.Lines -notcontains 'device') {
                throw "ADB device disconnected while scanning $pkg."
            }
            if (-not $quiet) { Write-Warning "Could not dump package $pkg; skipping." }
            continue
        }
        $codes = @(
            foreach ($dumpLine in $dump.Lines) {
                if ($dumpLine -cmatch 'Authority: "([0-9A-Z][^"]*)"') {
                    $Matches[1]
                }
            }
        )
        $codes = @($codes | Sort-Object -CaseSensitive -Unique)
        foreach ($code in $codes) {
            $results.Add([pscustomobject][ordered]@{
                package = $pkg
                secret_code = $code
            })
            if ($mode -eq 'text') {
                $textLines.Add("  $code")
                if (-not $quiet) { Write-Host "  $code" -ForegroundColor Green }
            }
        }
        if ($mode -eq 'text' -and $codes.Count -gt 0) { $textLines.Add('') }
    }

    # Output UTF-8 without a BOM; built-in serializers escape quotes and delimiters.
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    switch ($mode) {
        'csv' {
            $csvLines = New-Object 'System.Collections.Generic.List[string]'
            $csvLines.Add('manufacturer,model,os_version,package,secret_code')
            $rows = @(
                foreach ($result in $results) {
                    [pscustomobject][ordered]@{
                        manufacturer = $manufacturer
                        model = $model
                        os_version = $osVersion
                        package = $result.package
                        secret_code = $result.secret_code
                    }
                }
            )
            if ($rows.Count -gt 0) {
                foreach ($csvLine in ($rows | ConvertTo-Csv -NoTypeInformation | Select-Object -Skip 1)) {
                    $csvLines.Add($csvLine)
                }
            }
            [IO.File]::WriteAllLines($outputPath, $csvLines.ToArray(), $utf8)
        }
        'json' {
            $document = [ordered]@{
                manufacturer = $manufacturer
                model = $model
                os_version = $osVersion
                generated_at = $timestamp
                results = $results.ToArray()
            }
            $json = ConvertTo-Json -InputObject $document -Depth 5
            [IO.File]::WriteAllText($outputPath, $json + [Environment]::NewLine, $utf8)
        }
        default {
            [IO.File]::WriteAllLines($outputPath, $textLines.ToArray(), $utf8)
        }
    }
    if (-not $quiet) { Write-Host "Output written to: $outputFile" -ForegroundColor Green }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
