function Invoke-ApkExtractor {
    <#
    .SYNOPSIS
        Interactive APK extraction: pick a device, search apps, choose, extract.

    .DESCRIPTION
        A guided console workflow over Get-AndroidPackage and Export-AndroidApk.
        Search by any part of a package name (or a wildcard pattern), select results by
        number or range (1,3,5-7), and the chosen apps are extracted and verified.

    .PARAMETER OutputPath
        Root folder for extracted apps. Defaults to .\apks in the current directory.

    .PARAMETER Serial
        Device serial. If omitted and several devices are connected, you are asked to pick one.

    .PARAMETER GridView
        Pick packages in an Out-GridView window instead of the console (where available).

    .PARAMETER Archive
        Also write a .zip of each extracted app.

    .PARAMETER CaseId
        Optional case or ticket reference recorded in each manifest.json.

    .PARAMETER AdbPath
        Path to adb (or the folder containing it). By default adb is found automatically.

    .EXAMPLE
        Invoke-ApkExtractor

        Starts the interactive extractor.

    .EXAMPLE
        apke -OutputPath D:\Cases\2026-114 -CaseId 2026-114
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive console interface.')]
    [CmdletBinding()]
    [Alias('apke')]
    param(
        [string]$OutputPath = 'apks',

        [string]$Serial,

        [switch]$GridView,

        [switch]$Archive,

        [string]$CaseId,

        [string]$AdbPath
    )

    $adb = Resolve-AdbPath -AdbPath $AdbPath
    $outputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)

    Write-Host ''
    Write-Host "APK Extractor $script:ApkeModuleVersion" -ForegroundColor Cyan
    Write-Host "adb: $adb" -ForegroundColor DarkGray
    Write-Host ''

    if (-not $Serial) {
        $devices = @(Get-ApkeDeviceList -AdbPath $adb)
        $ready = @($devices | Where-Object { $_.State -eq 'device' })

        foreach ($notReady in @($devices | Where-Object { $_.State -ne 'device' })) {
            Write-Host (Get-ApkeStateHelp -Serial $notReady.Serial -State $notReady.State) -ForegroundColor Yellow
        }

        if ($ready.Count -eq 0) {
            if ($devices.Count -eq 0) {
                Write-Host ("No Android device detected. Connect a device with USB debugging enabled " +
                    "(Settings > About phone > tap 'Build number' 7 times, then Developer options > USB debugging), " +
                    "or pair one over Wi-Fi with Connect-AndroidDevice.") -ForegroundColor Yellow
            }
            return
        }

        if ($ready.Count -eq 1) {
            $Serial = $ready[0].Serial
        }
        else {
            Write-Host 'Connected devices:'
            for ($i = 0; $i -lt $ready.Count; $i++) {
                Write-Host ('{0,4}  {1}  {2}' -f ($i + 1), $ready[$i].Serial, $ready[$i].Model)
            }
            while (-not $Serial) {
                $answer = Read-Host -Prompt 'Device number (q to quit)'
                if ($answer -match '^\s*q') { return }
                try {
                    $picked = @(ConvertFrom-ApkeSelection -InputString $answer -Maximum $ready.Count)
                    if ($picked.Count -eq 1) { $Serial = $ready[$picked[0] - 1].Serial }
                    else { Write-Host 'Choose exactly one device.' -ForegroundColor Yellow }
                }
                catch {
                    Write-Host $_.Exception.Message -ForegroundColor Yellow
                }
            }
        }
    }

    $resolved = Resolve-ApkeDevice -AdbPath $adb -Serial $Serial
    $device = Get-ApkeDeviceInfo -AdbPath $adb -Device $resolved
    $label = (@($device.Manufacturer, $device.Model) | Where-Object { $_ }) -join ' '
    if (-not $label) { $label = $device.Serial }
    Write-Host ("Device: {0} - Android {1} (SDK {2}) - {3}" -f $label, $device.AndroidVersion, $device.SdkLevel, $device.Serial) -ForegroundColor Green
    Write-Host 'Reading installed packages...' -ForegroundColor DarkGray

    $packages = @(Get-AndroidPackage -Serial $device.Serial -AdbPath $adb)
    $thirdPartyCount = @($packages | Where-Object { $_.Type -eq 'ThirdParty' }).Count
    Write-Host ("{0} packages installed ({1} third-party, {2} system)." -f $packages.Count, $thirdPartyCount, ($packages.Count - $thirdPartyCount))

    $canGrid = $GridView -and [bool](Get-Command -Name Out-GridView -ErrorAction SilentlyContinue)
    if ($GridView -and -not $canGrid) {
        Write-Host 'Out-GridView is not available here; using the console picker.' -ForegroundColor Yellow
    }

    while ($true) {
        Write-Host ''
        $query = Read-Host -Prompt 'Search (Enter = third-party apps, * = everything, q = quit)'
        if ($null -eq $query) { return }
        $query = $query.Trim()
        if ($query -match '^(q|quit|exit)$') { return }

        if ($query -eq '') {
            $candidates = @($packages | Where-Object { $_.Type -eq 'ThirdParty' })
        }
        elseif ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($query)) {
            $candidates = @($packages | Where-Object { $_.PackageName -like $query })
        }
        else {
            $candidates = @($packages | Where-Object { $_.PackageName -like "*$query*" })
        }

        if ($candidates.Count -eq 0) {
            Write-Host 'No packages match.' -ForegroundColor Yellow
            continue
        }

        $chosen = @()
        if ($canGrid) {
            $chosen = @($candidates | Out-GridView -Title 'Select package(s) to extract' -PassThru)
        }
        else {
            $width = $candidates.Count.ToString().Length
            for ($i = 0; $i -lt $candidates.Count; $i++) {
                $color = 'Gray'
                if ($candidates[$i].Type -eq 'ThirdParty') { $color = 'White' }
                $line = '{0}  {1}' -f ($i + 1).ToString().PadLeft($width + 2), $candidates[$i].PackageName
                if ($candidates[$i].Type -eq 'System') { $line += '  (system)' }
                Write-Host $line -ForegroundColor $color
            }

            $selection = Read-Host -Prompt 'Extract which? (e.g. 1,3,5-7 or all; Enter to search again)'
            try {
                $indexes = @(ConvertFrom-ApkeSelection -InputString $selection -Maximum $candidates.Count)
            }
            catch {
                Write-Host $_.Exception.Message -ForegroundColor Yellow
                continue
            }
            $chosen = @($indexes | ForEach-Object { $candidates[$_ - 1] })
        }

        if ($chosen.Count -eq 0) { continue }

        $exportParameters = @{
            PackageName = @($chosen | ForEach-Object { $_.PackageName })
            OutputPath  = $outputRoot
            Serial      = $device.Serial
            AdbPath     = $adb
            Archive     = $Archive
        }
        if ($CaseId) { $exportParameters['CaseId'] = $CaseId }

        $results = @(Export-AndroidApk @exportParameters -ErrorVariable exportErrors -ErrorAction SilentlyContinue)

        foreach ($result in $results) {
            $size = ConvertTo-ApkeSizeString -Bytes $result.SizeBytes
            $splitNote = ''
            if ($result.FileCount -gt 1) { $splitNote = ", $($result.FileCount) files" }
            Write-Host ('  OK    {0} {1} ({2}{3}, verified: {4})' -f $result.PackageName, $result.VersionName, $size, $splitNote, $result.Verification) -ForegroundColor Green
            Write-Host "        $($result.Path)" -ForegroundColor DarkGray
        }
        foreach ($exportError in $exportErrors) {
            Write-Host "  FAIL  $($exportError.Exception.Message)" -ForegroundColor Red
        }
    }
}
