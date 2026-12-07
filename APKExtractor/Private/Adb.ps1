function Test-ApkeIsWindowsHost {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    if ($PSVersionTable.PSEdition -eq 'Desktop') { return $true }
    return [bool](Get-Variable -Name IsWindows -ValueOnly -ErrorAction SilentlyContinue)
}

function Test-ApkeIsMacHost {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    return [bool](Get-Variable -Name IsMacOS -ValueOnly -ErrorAction SilentlyContinue)
}

function Resolve-AdbPath {
    <#
    .SYNOPSIS
        Finds the adb executable.
    .DESCRIPTION
        Search order: -AdbPath, $env:APKE_ADB, adb on PATH, $env:ANDROID_HOME and
        $env:ANDROID_SDK_ROOT platform-tools, then the default Android SDK location
        for the current OS. A directory may be given instead of the executable.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$AdbPath
    )

    $exeName = 'adb'
    if (Test-ApkeIsWindowsHost) { $exeName = 'adb.exe' }

    $resolveCandidate = {
        param([string]$Candidate)
        if ([string]::IsNullOrWhiteSpace($Candidate)) { return $null }
        if (Test-Path -LiteralPath $Candidate -PathType Container) {
            $Candidate = Join-Path -Path $Candidate -ChildPath $exeName
        }
        if (Test-Path -LiteralPath $Candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $Candidate).ProviderPath
        }
        return $null
    }

    if ($AdbPath) {
        $found = & $resolveCandidate $AdbPath
        if ($found) { return $found }
        throw "adb was not found at '$AdbPath'."
    }

    $candidates = New-Object -TypeName System.Collections.Generic.List[string]
    if ($env:APKE_ADB) { $candidates.Add($env:APKE_ADB) }

    $onPath = Get-Command -Name 'adb' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($onPath) { $candidates.Add($onPath.Path) }

    foreach ($sdkRoot in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)) {
        if ($sdkRoot) { $candidates.Add((Join-Path -Path $sdkRoot -ChildPath 'platform-tools')) }
    }

    if (Test-ApkeIsWindowsHost) {
        if ($env:LOCALAPPDATA) {
            $candidates.Add((Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Android\Sdk\platform-tools'))
        }
    }
    elseif ($HOME) {
        if (Test-ApkeIsMacHost) {
            $candidates.Add((Join-Path -Path $HOME -ChildPath 'Library/Android/sdk/platform-tools'))
        }
        else {
            $candidates.Add((Join-Path -Path $HOME -ChildPath 'Android/Sdk/platform-tools'))
        }
    }

    foreach ($candidate in $candidates) {
        $found = & $resolveCandidate $candidate
        if ($found) { return $found }
    }

    throw ("adb was not found. Install Android SDK Platform Tools " +
        "(https://developer.android.com/tools/releases/platform-tools), then either add it to PATH, " +
        "set `$env:APKE_ADB, or pass -AdbPath.")
}

function ConvertTo-ApkeQuotedArgument {
    <#
    .SYNOPSIS
        Quotes one argument using the rules of CommandLineToArgvW / the MS C runtime.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Argument
    )

    if ($Argument.Length -gt 0 -and $Argument -notmatch '[\s"]') { return $Argument }

    $builder = New-Object -TypeName System.Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0
    foreach ($ch in $Argument.ToCharArray()) {
        if ($ch -eq [char]'\') {
            $backslashes++
            continue
        }
        if ($ch -eq [char]'"') {
            [void]$builder.Append([char]'\', (2 * $backslashes) + 1)
            [void]$builder.Append([char]'"')
        }
        else {
            if ($backslashes -gt 0) { [void]$builder.Append([char]'\', $backslashes) }
            [void]$builder.Append($ch)
        }
        $backslashes = 0
    }
    if ($backslashes -gt 0) { [void]$builder.Append([char]'\', 2 * $backslashes) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function ConvertTo-ApkeAdbResult {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [int]$ExitCode,
        [AllowEmptyString()][string]$StdOut,
        [AllowEmptyString()][string]$StdErr,
        [string]$CommandLine
    )

    if ($null -eq $StdOut) { $StdOut = '' }
    if ($null -eq $StdErr) { $StdErr = '' }
    $lines = @($StdOut -split '\r?\n' | ForEach-Object { $_.TrimEnd([char]13) } | Where-Object { $_ -ne '' })

    [pscustomobject]@{
        ExitCode    = $ExitCode
        StdOut      = $StdOut
        StdErr      = $StdErr
        Lines       = $lines
        CommandLine = $CommandLine
    }
}

function Invoke-Adb {
    <#
    .SYNOPSIS
        Runs adb and captures exit code, stdout and stderr without relying on
        native-command stream behaviour (which differs between PowerShell 5.1 and 7).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$AdbPath,

        [string]$Serial,

        [Parameter(Mandatory)]
        [string[]]$Arguments,

        [ValidateRange(0, 86400)]
        [int]$TimeoutSeconds = 300,

        [switch]$AllowFailure
    )

    $allArguments = New-Object -TypeName System.Collections.Generic.List[string]
    if ($Serial) {
        $allArguments.Add('-s')
        $allArguments.Add($Serial)
    }
    foreach ($argument in $Arguments) { $allArguments.Add($argument) }

    $commandLine = 'adb ' + (($allArguments | ForEach-Object { ConvertTo-ApkeQuotedArgument -Argument $_ }) -join ' ')
    Write-Verbose -Message $commandLine

    $startInfo = New-Object -TypeName System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $AdbPath
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $startInfo.StandardOutputEncoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
    $startInfo.StandardErrorEncoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false

    if ($startInfo | Get-Member -Name ArgumentList -MemberType Property) {
        foreach ($argument in $allArguments) { $startInfo.ArgumentList.Add($argument) }
    }
    else {
        $startInfo.Arguments = ($allArguments | ForEach-Object { ConvertTo-ApkeQuotedArgument -Argument $_ }) -join ' '
    }

    $process = New-Object -TypeName System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
    }
    catch {
        throw "Failed to start adb at '$AdbPath': $($_.Exception.Message)"
    }

    try {
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()

        $timeoutMs = -1
        if ($TimeoutSeconds -gt 0) { $timeoutMs = $TimeoutSeconds * 1000 }
        if (-not $process.WaitForExit($timeoutMs)) {
            try { $process.Kill() } catch { Write-Verbose -Message "Could not stop adb: $($_.Exception.Message)" }
            throw "adb did not finish within $TimeoutSeconds seconds: $commandLine"
        }
        $process.WaitForExit()

        $result = ConvertTo-ApkeAdbResult -ExitCode $process.ExitCode -StdOut $stdoutTask.Result -StdErr $stderrTask.Result -CommandLine $commandLine
    }
    finally {
        $process.Dispose()
    }

    if ($result.ExitCode -ne 0 -and -not $AllowFailure) {
        $detail = ($result.StdErr + ' ' + $result.StdOut).Trim()
        throw "$commandLine failed (exit code $($result.ExitCode)): $detail"
    }

    return $result
}

function Get-ApkeAdbVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$AdbPath
    )

    $result = Invoke-Adb -AdbPath $AdbPath -Arguments @('version') -AllowFailure -TimeoutSeconds 30
    $lines = @($result.Lines | Where-Object { $_ -match '^(Android Debug Bridge version|Version)\s' })
    if ($lines.Count -eq 0) { return $null }
    return ($lines -join '; ')
}
