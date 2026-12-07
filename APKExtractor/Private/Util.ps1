function ConvertFrom-ApkeSelection {
    <#
    .SYNOPSIS
        Turns a selection such as '1,3,5-7' or 'all' into 1-based indexes.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$InputString,

        [Parameter(Mandatory)]
        [ValidateRange(0, [int]::MaxValue)]
        [int]$Maximum
    )

    $trimmed = $InputString.Trim()
    if ($trimmed -eq '') { return }
    if ($trimmed -match '^(a|all|\*)$') {
        if ($Maximum -gt 0) { 1..$Maximum }
        return
    }

    $selected = New-Object -TypeName System.Collections.Generic.List[int]
    foreach ($part in ($trimmed -split '[,\s]+')) {
        if ($part -eq '') { continue }
        $from = 0
        $to = 0
        if ($part -match '^(?<from>\d+)-(?<to>\d+)$') {
            $from = [int]$Matches['from']
            $to = [int]$Matches['to']
            if ($from -gt $to) { $from, $to = $to, $from }
        }
        elseif ($part -match '^\d+$') {
            $from = [int]$part
            $to = $from
        }
        else {
            throw "'$part' is not a number or a range like 3-7."
        }

        if ($from -lt 1 -or $to -gt $Maximum) {
            throw "'$part' is out of range; choose between 1 and $Maximum."
        }
        for ($n = $from; $n -le $to; $n++) {
            if (-not $selected.Contains($n)) { $selected.Add($n) }
        }
    }
    $selected.ToArray()
}

function Get-ApkeSafeName {
    <#
    .SYNOPSIS
        Makes a string safe to use as a file or folder name on Windows, macOS and Linux.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Name
    )

    if ([string]::IsNullOrWhiteSpace($Name)) { return '_' }
    $safe = $Name -replace '[<>:"/\\|?*\[\]\x00-\x1F]', '_'
    $safe = $safe.Trim().TrimEnd('.')
    if ($safe -match '^(CON|PRN|AUX|NUL|COM\d|LPT\d)$') { $safe = "_$safe" }
    if ($safe.Length -gt 100) { $safe = $safe.Substring(0, 100) }
    if ($safe -eq '') { return '_' }
    return $safe
}

function Write-ApkeTextFile {
    <#
    .SYNOPSIS
        Writes text as UTF-8 without a byte order mark, identically on PowerShell 5.1 and 7.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Value
    )

    $encoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText($Path, $Value, $encoding)
}

function ConvertTo-ApkeSizeString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [long]$Bytes
    )

    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return "$Bytes B"
}

function Get-ApkeHostInfo {
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param()

    $os = [System.Environment]::OSVersion.VersionString
    try {
        $os = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription.Trim()
    }
    catch {
        Write-Verbose -Message 'RuntimeInformation is not available; using Environment.OSVersion.'
    }

    [ordered]@{
        computerName      = [System.Environment]::MachineName
        userName          = [System.Environment]::UserName
        operatingSystem   = $os
        powershellVersion = $PSVersionTable.PSVersion.ToString()
    }
}

function Get-ApkeUtcTimestamp {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return [System.DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [System.Globalization.CultureInfo]::InvariantCulture)
}
