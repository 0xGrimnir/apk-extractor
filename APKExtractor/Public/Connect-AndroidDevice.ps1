function Connect-AndroidDevice {
    <#
    .SYNOPSIS
        Connects to a device over Wi-Fi (Android 11+ Wireless debugging), pairing first if needed.

    .DESCRIPTION
        On the device, open Developer options > Wireless debugging. The main screen shows the
        IP address and port to connect to. The first time, tap 'Pair device with pairing code'
        and pass that screen's address and six-digit code with -PairingAddress and -PairingCode.

    .PARAMETER Address
        The host:port shown on the Wireless debugging screen.

    .PARAMETER PairingAddress
        The host:port shown on the 'Pair device with pairing code' screen.

    .PARAMETER PairingCode
        The pairing code shown on the 'Pair device with pairing code' screen.

    .PARAMETER AdbPath
        Path to adb (or the folder containing it). By default adb is found automatically.

    .EXAMPLE
        Connect-AndroidDevice 192.168.1.40:37115 -PairingAddress 192.168.1.40:40251 -PairingCode 482913

        Pairs with the phone, connects, and returns the device.

    .EXAMPLE
        Connect-AndroidDevice 192.168.1.40:37115

        Reconnects to a phone that was paired before.
    #>
    [CmdletBinding()]
    [OutputType('APKExtractor.Device')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidatePattern('^\S+:\d{1,5}$')]
        [string]$Address,

        [ValidatePattern('^\S+:\d{1,5}$')]
        [string]$PairingAddress,

        [ValidatePattern('^\d{6}$')]
        [string]$PairingCode,

        [string]$AdbPath
    )

    if ([bool]$PairingAddress -ne [bool]$PairingCode) {
        throw 'Pass -PairingAddress and -PairingCode together.'
    }

    $adb = Resolve-AdbPath -AdbPath $AdbPath

    if ($PairingAddress) {
        $pair = Invoke-Adb -AdbPath $adb -Arguments @('pair', $PairingAddress, $PairingCode) -AllowFailure -TimeoutSeconds 60
        if ($pair.StdOut -notmatch 'Successfully paired') {
            throw "Pairing with $PairingAddress failed: $(($pair.StdErr + ' ' + $pair.StdOut).Trim())"
        }
        Write-Verbose -Message "Paired with $PairingAddress."
    }

    $connect = Invoke-Adb -AdbPath $adb -Arguments @('connect', $Address) -AllowFailure -TimeoutSeconds 60
    if ($connect.StdOut -notmatch '(already )?connected to ') {
        throw "Could not connect to ${Address}: $(($connect.StdErr + ' ' + $connect.StdOut).Trim())"
    }

    $device = Get-ApkeDeviceList -AdbPath $adb | Where-Object { $_.Serial -eq $Address } | Select-Object -First 1
    if (-not $device) {
        throw "adb reported a connection to $Address, but the device is not listed by 'adb devices'."
    }
    if ($device.State -ne 'device') {
        Write-Warning -Message (Get-ApkeStateHelp -Serial $device.Serial -State $device.State)
    }
    Get-ApkeDeviceInfo -AdbPath $adb -Device $device
}
