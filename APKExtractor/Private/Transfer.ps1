function Copy-ApkeRemoteFile {
    <#
    .SYNOPSIS
        Pulls one file from the device. If a direct pull is refused, copies the file
        to /data/local/tmp first, pulls that copy, and removes it afterwards.
    .OUTPUTS
        The transfer method used.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$AdbPath,
        [Parameter(Mandatory)][string]$Serial,
        [Parameter(Mandatory)][string]$RemotePath,
        [Parameter(Mandatory)][string]$LocalPath
    )

    if (-not (Test-ApkeRemotePath -Path $RemotePath)) {
        throw "Refusing to read unexpected device path '$RemotePath'."
    }

    $pull = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('pull', $RemotePath, $LocalPath) -AllowFailure -TimeoutSeconds 3600
    if ($pull.ExitCode -eq 0 -and (Test-Path -LiteralPath $LocalPath -PathType Leaf)) {
        return 'adb pull'
    }

    $firstError = ($pull.StdErr + ' ' + $pull.StdOut).Trim()
    Write-Verbose -Message "Direct pull of '$RemotePath' failed ($firstError); retrying through /data/local/tmp."
    if (Test-Path -LiteralPath $LocalPath) { Remove-Item -LiteralPath $LocalPath -Force }

    $temp = '/data/local/tmp/apke-' + [guid]::NewGuid().ToString('N') + '.apk'
    try {
        $copyCommand = "cp '{0}' '{1}' && echo APKE_COPY_OK" -f $RemotePath, $temp
        $copy = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('shell', $copyCommand) -AllowFailure -TimeoutSeconds 600
        if ($copy.StdOut -notmatch 'APKE_COPY_OK') {
            throw "Could not read '$RemotePath' from the device: $firstError"
        }

        $retry = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('pull', $temp, $LocalPath) -AllowFailure -TimeoutSeconds 3600
        if ($retry.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $LocalPath -PathType Leaf)) {
            throw "adb pull failed for '$RemotePath': $(($retry.StdErr + ' ' + $retry.StdOut).Trim())"
        }
        return 'adb pull via /data/local/tmp'
    }
    finally {
        $null = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('shell', ("rm -f '{0}'" -f $temp)) -AllowFailure -TimeoutSeconds 60
    }
}

function Get-ApkeRemoteFileInfo {
    <#
    .SYNOPSIS
        Asks the device for a file's SHA-256 and size, so the local copy can be verified.
        Either value is $null when the device cannot provide it.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$AdbPath,
        [Parameter(Mandatory)][string]$Serial,
        [Parameter(Mandatory)][string]$RemotePath
    )

    if (-not (Test-ApkeRemotePath -Path $RemotePath)) {
        throw "Refusing to read unexpected device path '$RemotePath'."
    }

    $command = 'sha256sum ''{0}'' 2>/dev/null; echo "APKE_SIZE=$(stat -c %s ''{0}'' 2>/dev/null)"' -f $RemotePath
    $result = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('shell', $command) -AllowFailure -TimeoutSeconds 600

    $sha256 = $null
    $size = $null
    foreach ($line in $result.Lines) {
        if ($null -eq $sha256 -and $line -match '^(?<hash>[0-9a-fA-F]{64})\s') {
            $sha256 = $Matches['hash'].ToLowerInvariant()
        }
        elseif ($line -match '^APKE_SIZE=(?<size>\d+)\s*$') {
            $size = [long]$Matches['size']
        }
    }

    [pscustomobject]@{
        Sha256 = $sha256
        Size   = $size
    }
}
