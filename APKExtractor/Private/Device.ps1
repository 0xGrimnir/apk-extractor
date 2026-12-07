function ConvertFrom-ApkeDeviceList {
    <#
    .SYNOPSIS
        Parses the output of 'adb devices -l'.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Line
    )

    foreach ($entry in $Line) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        if ($entry -match '^\s*\*' -or $entry -match '^List of devices') { continue }
        if ($entry -notmatch '^(?<serial>\S+)\s+(?<state>no permissions|\S+)(?<rest>.*)$') { continue }

        $serial = $Matches['serial']
        $state = $Matches['state']
        $rest = $Matches['rest']

        $properties = @{}
        foreach ($match in [regex]::Matches($rest, '(?<key>[A-Za-z_]+):(?<value>\S+)')) {
            $properties[$match.Groups['key'].Value] = $match.Groups['value'].Value
        }

        $connection = 'USB'
        if ($serial -match '^emulator-\d+$') { $connection = 'Emulator' }
        elseif ($serial -match ':\d+$' -or $serial -match '\._adb-tls-connect\.') { $connection = 'Network' }

        $transportId = $null
        if ($properties.ContainsKey('transport_id')) { $transportId = [int]$properties['transport_id'] }

        $model = $null
        if ($properties.ContainsKey('model')) { $model = $properties['model'] -replace '_', ' ' }

        [pscustomobject]@{
            Serial      = $serial
            State       = $state
            Model       = $model
            Product     = $properties['product']
            DeviceName  = $properties['device']
            TransportId = $transportId
            Connection  = $connection
        }
    }
}

function Get-ApkeDeviceList {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$AdbPath
    )

    $result = Invoke-Adb -AdbPath $AdbPath -Arguments @('devices', '-l') -TimeoutSeconds 60
    ConvertFrom-ApkeDeviceList -Line $result.Lines
}

function ConvertFrom-ApkeGetprop {
    <#
    .SYNOPSIS
        Parses 'getprop' output ([key]: [value]) into a hashtable.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Line
    )

    $properties = @{}
    foreach ($entry in $Line) {
        if ($entry -match '^\[(?<key>[^\]]+)\]:\s*\[(?<value>.*)\]\s*$') {
            $properties[$Matches['key']] = $Matches['value']
        }
    }
    return $properties
}

function Get-ApkeStateHelp {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Serial,
        [Parameter(Mandatory)][string]$State
    )

    switch ($State) {
        'unauthorized' {
            return ("Device '$Serial' is unauthorized. Unlock it and accept the 'Allow USB debugging?' prompt. " +
                "If no prompt appears: unplug the device, open Developer options and tap 'Revoke USB debugging authorizations', " +
                "run 'adb kill-server', reconnect, and accept the prompt.")
        }
        'offline' {
            return ("Device '$Serial' is offline. Reconnect the cable (or re-enable Wireless debugging), " +
                "then run 'adb kill-server' and try again.")
        }
        'no permissions' {
            return ("adb has no permission to access device '$Serial'. On Linux, install the android-udev rules " +
                "(or add a udev rule for the device) and make sure your user is in the 'plugdev' group, then reconnect.")
        }
        default {
            return "Device '$Serial' is in state '$State'; it must be in state 'device' (booted, USB debugging enabled and authorized)."
        }
    }
}

function Resolve-ApkeDevice {
    <#
    .SYNOPSIS
        Picks the target device: the given serial, or the only ready device.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$AdbPath,

        [string]$Serial
    )

    $devices = @(Get-ApkeDeviceList -AdbPath $AdbPath)
    $target = $null

    if ($Serial) {
        $target = $devices | Where-Object { $_.Serial -eq $Serial } | Select-Object -First 1
        if (-not $target) {
            $known = ($devices | ForEach-Object { "$($_.Serial) ($($_.State))" }) -join ', '
            if (-not $known) { $known = 'none' }
            throw "Device '$Serial' is not connected. Connected devices: $known."
        }
    }
    else {
        $ready = @($devices | Where-Object { $_.State -eq 'device' })
        if ($ready.Count -eq 1) {
            $target = $ready[0]
        }
        elseif ($ready.Count -gt 1) {
            $list = ($ready | ForEach-Object {
                    if ($_.Model) { "$($_.Serial) [$($_.Model)]" } else { $_.Serial }
                }) -join ', '
            throw "More than one device is connected ($list). Choose one with -Serial."
        }
        elseif ($devices.Count -gt 0) {
            $target = $devices[0]
        }
        else {
            throw ("No Android device detected. Connect a device with USB debugging enabled " +
                "(Settings > About phone > tap 'Build number' 7 times, then Developer options > USB debugging), " +
                "or pair one over Wi-Fi with Connect-AndroidDevice.")
        }
    }

    if ($target.State -ne 'device') {
        throw (Get-ApkeStateHelp -Serial $target.Serial -State $target.State)
    }

    return $target
}

function Get-ApkeDeviceInfo {
    <#
    .SYNOPSIS
        Builds a device object from an 'adb devices -l' entry plus getprop details.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$AdbPath,

        [Parameter(Mandatory)]
        [pscustomobject]$Device
    )

    $props = @{}
    if ($Device.State -eq 'device') {
        $result = Invoke-Adb -AdbPath $AdbPath -Serial $Device.Serial -Arguments @('shell', 'getprop') -AllowFailure -TimeoutSeconds 60
        if ($result.ExitCode -eq 0) {
            $props = ConvertFrom-ApkeGetprop -Line $result.Lines
        }
    }

    $sdk = $null
    if ($props['ro.build.version.sdk'] -match '^\d+$') { $sdk = [int]$props['ro.build.version.sdk'] }

    $model = $Device.Model
    if ($props['ro.product.model']) { $model = $props['ro.product.model'] }

    $output = [pscustomobject]@{
        Serial           = $Device.Serial
        State            = $Device.State
        Manufacturer     = $props['ro.product.manufacturer']
        Model            = $model
        AndroidVersion   = $props['ro.build.version.release']
        SdkLevel         = $sdk
        SecurityPatch    = $props['ro.build.version.security_patch']
        Abi              = $props['ro.product.cpu.abi']
        BuildFingerprint = $props['ro.build.fingerprint']
        Connection       = $Device.Connection
        Product          = $Device.Product
        TransportId      = $Device.TransportId
    }
    $output.PSObject.TypeNames.Insert(0, 'APKExtractor.Device')
    return $output
}
