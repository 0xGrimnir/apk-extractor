function Test-ApkePackageName {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()]
        [string]$Name
    )

    return ($Name -match '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$')
}

function Test-ApkeRemotePath {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()]
        [string]$Path
    )

    return ($Path -match "^/[^'\r\n\x00]+$")
}

function ConvertFrom-ApkePackageList {
    <#
    .SYNOPSIS
        Parses 'pm list packages' output (with or without -f, -U, -i, --show-versioncode).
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
        $entry = $entry.Trim()

        $path = $null
        $name = $null
        $rest = ''
        if ($entry -match '^package:(?<path>/\S+?\.apk)=(?<name>[A-Za-z0-9_.]+)(?<rest>.*)$') {
            $path = $Matches['path']
            $name = $Matches['name']
            $rest = $Matches['rest']
        }
        elseif ($entry -match '^package:(?<name>[A-Za-z0-9_.]+)(?<rest>.*)$') {
            $name = $Matches['name']
            $rest = $Matches['rest']
        }
        else {
            continue
        }

        $versionCode = $null
        if ($rest -match '\bversionCode:(?<value>-?\d+)') { $versionCode = [long]$Matches['value'] }

        $uid = $null
        if ($rest -match '\buid:(?<value>\d+)') { $uid = [int]$Matches['value'] }

        $installer = $null
        if ($rest -match '\binstaller=(?<value>\S+)') {
            if ($Matches['value'] -ne 'null') { $installer = $Matches['value'] }
        }

        [pscustomobject]@{
            PackageName = $name
            ApkPath     = $path
            VersionCode = $versionCode
            Uid         = $uid
            Installer   = $installer
        }
    }
}

function Test-ApkePmError {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Result
    )

    if ($Result.ExitCode -ne 0) { return $true }
    $text = $Result.StdOut + "`n" + $Result.StdErr
    return ($text -match '(?m)^\s*(Error|Unknown option|Exception|java\.lang\.)')
}

function Get-ApkePackageList {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$AdbPath,
        [Parameter(Mandatory)][string]$Serial,
        [ValidateSet('All', 'ThirdParty', 'System')][string]$Type = 'All',
        [Nullable[int]]$User
    )

    $arguments = New-Object -TypeName System.Collections.Generic.List[string]
    foreach ($a in @('shell', 'pm', 'list', 'packages', '-f')) { $arguments.Add($a) }
    if ($Type -eq 'ThirdParty') { $arguments.Add('-3') }
    if ($Type -eq 'System') { $arguments.Add('-s') }
    if ($null -ne $User) {
        $arguments.Add('--user')
        $arguments.Add([string]$User)
    }

    # Newer Android versions can report uid, installer and versionCode in the same call.
    $extended = @($arguments) + @('-U', '-i', '--show-versioncode')
    $result = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments $extended -AllowFailure -TimeoutSeconds 120
    if (Test-ApkePmError -Result $result) {
        Write-Verbose -Message 'Extended package listing is not supported on this device; using the basic listing.'
        $result = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @($arguments) -AllowFailure -TimeoutSeconds 120
        if (Test-ApkePmError -Result $result) {
            throw "Could not list packages on '$Serial': $(($result.StdErr + ' ' + $result.StdOut).Trim())"
        }
    }

    ConvertFrom-ApkePackageList -Line $result.Lines
}

function Get-ApkeRemotePath {
    <#
    .SYNOPSIS
        Returns every APK path (base plus splits) for an installed package.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$AdbPath,
        [Parameter(Mandatory)][string]$Serial,
        [Parameter(Mandatory)][string]$PackageName,
        [Nullable[int]]$User
    )

    if (-not (Test-ApkePackageName -Name $PackageName)) {
        throw "'$PackageName' is not a valid Android package name."
    }

    $arguments = New-Object -TypeName System.Collections.Generic.List[string]
    foreach ($a in @('shell', 'pm', 'path')) { $arguments.Add($a) }
    if ($null -ne $User) {
        $arguments.Add('--user')
        $arguments.Add([string]$User)
    }
    $arguments.Add($PackageName)

    $result = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @($arguments) -AllowFailure -TimeoutSeconds 60
    $paths = @($result.Lines | Where-Object { $_ -match '^package:' } | ForEach-Object { $_.Substring(8).Trim() })

    foreach ($path in $paths) {
        if (-not (Test-ApkeRemotePath -Path $path)) {
            throw "Unexpected APK path reported for '$PackageName': '$path'."
        }
    }

    # base.apk first, then splits in name order, so output is stable.
    $paths | Sort-Object -Property @{ Expression = { if ($_ -match '/base\.apk$') { 0 } else { 1 } } }, @{ Expression = { $_ } }
}

function ConvertFrom-ApkeDumpsysOutput {
    <#
    .SYNOPSIS
        Extracts version, install and SDK details from 'dumpsys package <name>' output.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Line,

        [Parameter(Mandatory)]
        [string]$PackageName
    )

    $start = -1
    $header = '^\s*Package \[' + [regex]::Escape($PackageName) + '\]'
    for ($i = 0; $i -lt $Line.Count; $i++) {
        if ($Line[$i] -match $header) {
            $start = $i
            break
        }
    }
    if ($start -lt 0) { return $null }

    $block = New-Object -TypeName System.Collections.Generic.List[string]
    for ($j = $start + 1; $j -lt $Line.Count; $j++) {
        $current = $Line[$j]
        if ($current -match '^\s*Package \[' -or $current -match '^\S') { break }
        $block.Add($current)
    }
    $text = $block -join "`n"

    $first = {
        param([string]$Pattern)
        $match = [regex]::Match($text, $Pattern, [System.Text.RegularExpressions.RegexOptions]::Multiline)
        if ($match.Success) { return $match.Groups[1].Value.Trim() }
        return $null
    }

    $versionCode = & $first '\bversionCode=(-?\d+)'
    $minSdk = & $first '\bminSdk=(\d+)'
    $targetSdk = & $first '\btargetSdk=(\d+)'
    $installer = & $first '\binstallerPackageName=(\S+)'
    if ($installer -eq 'null') { $installer = $null }
    $flags = & $first '^\s*pkgFlags=\[(.*)\]'

    $isSystem = $null
    if ($null -ne $flags) { $isSystem = (" $flags " -match '\sSYSTEM\s') }

    $result = [pscustomobject]@{
        VersionName      = & $first '^\s*versionName=(.*)$'
        VersionCode      = $null
        MinSdk           = $null
        TargetSdk        = $null
        FirstInstallTime = & $first '^\s*firstInstallTime=(.+)$'
        LastUpdateTime   = & $first '^\s*lastUpdateTime=(.+)$'
        Installer        = $installer
        CodePath         = & $first '^\s*codePath=(\S+)'
        IsSystem         = $isSystem
    }
    if ($versionCode) { $result.VersionCode = [long]$versionCode }
    if ($minSdk) { $result.MinSdk = [int]$minSdk }
    if ($targetSdk) { $result.TargetSdk = [int]$targetSdk }
    return $result
}

function Get-ApkePackageDetail {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$AdbPath,
        [Parameter(Mandatory)][string]$Serial,
        [Parameter(Mandatory)][string]$PackageName
    )

    if (-not (Test-ApkePackageName -Name $PackageName)) {
        throw "'$PackageName' is not a valid Android package name."
    }

    $result = Invoke-Adb -AdbPath $AdbPath -Serial $Serial -Arguments @('shell', 'dumpsys', 'package', $PackageName) -AllowFailure -TimeoutSeconds 120
    if ($result.ExitCode -ne 0) { return $null }
    ConvertFrom-ApkeDumpsysOutput -Line $result.Lines -PackageName $PackageName
}
