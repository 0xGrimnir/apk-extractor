#Requires -Version 5.1
<#
.SYNOPSIS
    APK Extractor launcher. Runs the interactive extractor, or extracts the packages you name.

.DESCRIPTION
    Loads the APKExtractor module from this folder, so it works straight from a clone with
    no installation. With no package names, starts the interactive picker. With package
    names, extracts them directly.

.EXAMPLE
    ./apke.ps1

    Interactive mode.

.EXAMPLE
    ./apke.ps1 com.example.app org.example.other -OutputPath D:\Cases\2026-114 -Archive

    Extracts two apps without prompting.

.NOTES
    Author: Tyler L. Jones
    If script execution is blocked, run: powershell -ExecutionPolicy Bypass -File .\apke.ps1
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments)]
    [string[]]$PackageName,

    [string]$OutputPath = 'apks',

    [string]$Serial,

    [switch]$Archive,

    [switch]$GridView,

    [switch]$Force,

    [string]$CaseId,

    [string]$AdbPath
)

$modulePath = Join-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath 'APKExtractor') -ChildPath 'APKExtractor.psd1'
Import-Module -Name $modulePath -Force -ErrorAction Stop

$common = @{ OutputPath = $OutputPath }
if ($Serial) { $common['Serial'] = $Serial }
if ($AdbPath) { $common['AdbPath'] = $AdbPath }
if ($CaseId) { $common['CaseId'] = $CaseId }

if ($PackageName) {
    Export-AndroidApk -PackageName $PackageName -Archive:$Archive -Force:$Force @common
}
else {
    Invoke-ApkExtractor -Archive:$Archive -GridView:$GridView @common
}
