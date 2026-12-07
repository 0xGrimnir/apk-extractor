function Get-AndroidDevice {
    <#
    .SYNOPSIS
        Lists Android devices visible to adb, with model, Android version and build details.

    .DESCRIPTION
        Wraps 'adb devices -l' and 'getprop'. Devices that are unauthorized, offline or
        inaccessible are still returned, with a warning that explains how to fix them.

    .PARAMETER Serial
        One or more serials to return. Wildcards are supported. Defaults to all devices.

    .PARAMETER AdbPath
        Path to adb (or the folder containing it). By default adb is found automatically.

    .EXAMPLE
        Get-AndroidDevice

        Lists every connected device.

    .EXAMPLE
        Get-AndroidDevice -Serial emulator-* | Format-List *

        Shows full details for every emulator.
    #>
    [CmdletBinding()]
    [OutputType('APKExtractor.Device')]
    param(
        [Parameter(Position = 0, ValueFromPipelineByPropertyName)]
        [SupportsWildcards()]
        [string[]]$Serial = '*',

        [string]$AdbPath
    )

    begin {
        $adb = Resolve-AdbPath -AdbPath $AdbPath
        $devices = @(Get-ApkeDeviceList -AdbPath $adb)
        $seen = @{}
        if ($devices.Count -eq 0) {
            Write-Warning -Message 'No Android devices detected. Check the cable, enable USB debugging, or pair over Wi-Fi with Connect-AndroidDevice.'
        }
    }

    process {
        foreach ($pattern in $Serial) {
            $matched = @($devices | Where-Object { $_.Serial -like $pattern })
            if ($matched.Count -eq 0) {
                if (-not [System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($pattern)) {
                    Write-Error -Message "No device with serial '$pattern' is connected." -Category ObjectNotFound -TargetObject $pattern
                }
                continue
            }

            foreach ($device in $matched) {
                if ($seen.ContainsKey($device.Serial)) { continue }
                $seen[$device.Serial] = $true

                if ($device.State -ne 'device') {
                    Write-Warning -Message (Get-ApkeStateHelp -Serial $device.Serial -State $device.State)
                }
                Get-ApkeDeviceInfo -AdbPath $adb -Device $device
            }
        }
    }
}
