<#
.SYNOPSIS
    Installs Pester if needed, runs the test suite, and reports failures as
    GitHub Actions annotations. Exits non-zero when any test fails.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

if (-not (Get-Module -ListAvailable -Name Pester | Where-Object { $_.Version -ge [version]'5.5.0' })) {
    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
    Install-Module -Name Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
}
Import-Module -Name Pester -MinimumVersion 5.5.0

Write-Host ("PowerShell {0} ({1}) on {2}" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, [System.Environment]::OSVersion.VersionString)

$config = New-PesterConfiguration
$config.Run.Path = $PSScriptRoot
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
$result = Invoke-Pester -Configuration $config

if ($env:GITHUB_ACTIONS -eq 'true') {
    $escape = { param($text) ([string]$text) -replace '%', '%25' -replace '\r', '%0D' -replace '\n', '%0A' }
    $escapeTitle = { param($text) (& $escape $text) -replace ':', '%3A' -replace ',', '%2C' }

    foreach ($test in @($result.Failed)) {
        $record = @($test.ErrorRecord)[0]
        Write-Host ('::error title={0}::{1}' -f (& $escapeTitle $test.ExpandedPath), (& $escape $record.Exception.Message))
    }
    $failedSetup = @($result.FailedBlocks) + @($result.Containers | Where-Object { $_.Result -eq 'Failed' })
    foreach ($block in $failedSetup) {
        foreach ($record in @($block.ErrorRecord)) {
            Write-Host ('::error title={0}::{1}' -f (& $escapeTitle "Setup $($block.Name)"), (& $escape $record.Exception.Message))
        }
    }
}

if ($result.Result -ne 'Passed') { exit 1 }
exit 0
