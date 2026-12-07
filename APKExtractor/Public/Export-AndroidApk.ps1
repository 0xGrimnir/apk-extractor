function Export-AndroidApk {
    <#
    .SYNOPSIS
        Extracts installed apps from an Android device, including every split APK.

    .DESCRIPTION
        For each package, pulls the base APK and all split APKs into
        <OutputPath>/<package>/<versionName>_<versionCode>/, then:

          - hashes every file with SHA-256 and, unless -SkipVerification is used, checks
            the hash (or, on devices without sha256sum, the size) against the file on the device
          - writes SHA256SUMS (verifiable with 'sha256sum -c') and manifest.json, which records
            the device, package, host, adb version, examiner and per-file hashes

        Files are written to a temporary folder and only moved into place once every file has
        been pulled and verified, so a failed or interrupted extraction never leaves a partial
        result behind. No administrator rights are needed.

    .PARAMETER PackageName
        One or more package names, e.g. com.example.app. Accepts pipeline input, including
        objects from Get-AndroidPackage.

    .PARAMETER OutputPath
        Root folder for extracted apps. Defaults to .\apks in the current directory.

    .PARAMETER Serial
        Device serial. Required only when more than one device is connected.

    .PARAMETER User
        Android user (profile) ID, e.g. 10 for a work profile. Defaults to the current user.

    .PARAMETER Archive
        Also write a .zip of the extracted folder next to it.

    .PARAMETER SkipVerification
        Skip comparing each pulled file against the copy on the device.

    .PARAMETER Force
        Re-extract a version that was already extracted, replacing it.

    .PARAMETER CaseId
        Optional case or ticket reference recorded in manifest.json.

    .PARAMETER Examiner
        Name recorded in manifest.json. Defaults to the current user name.

    .PARAMETER AdbPath
        Path to adb (or the folder containing it). By default adb is found automatically.

    .EXAMPLE
        Export-AndroidApk com.example.app

        Extracts one app into .\apks\com.example.app\<version>\.

    .EXAMPLE
        Get-AndroidPackage -Type ThirdParty | Export-AndroidApk -OutputPath D:\Cases\2026-114 -CaseId 2026-114 -Archive

        Extracts every user-installed app, records the case ID, and zips each one.

    .EXAMPLE
        Export-AndroidApk com.example.app -WhatIf

        Shows what would be extracted without pulling anything.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType('APKExtractor.ExportResult')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name')]
        [string[]]$PackageName,

        [Parameter(Position = 1)]
        [string]$OutputPath = 'apks',

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Serial,

        [Nullable[int]]$User,

        [switch]$Archive,

        [switch]$SkipVerification,

        [switch]$Force,

        [string]$CaseId,

        [string]$Examiner = [System.Environment]::UserName,

        [string]$AdbPath
    )

    begin {
        $adb = Resolve-AdbPath -AdbPath $AdbPath
        $adbVersion = Get-ApkeAdbVersion -AdbPath $adb
        $outputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
        $hostInfo = Get-ApkeHostInfo
        $deviceCache = @{}
        $caseIdValue = $null
        if ($CaseId) { $caseIdValue = $CaseId }
        $examinerValue = $null
        if ($Examiner) { $examinerValue = $Examiner }
    }

    process {
        $cacheKey = '<auto>'
        if ($Serial) { $cacheKey = $Serial }

        if (-not $deviceCache.ContainsKey($cacheKey)) {
            try {
                $resolved = Resolve-ApkeDevice -AdbPath $adb -Serial $Serial
                $deviceCache[$cacheKey] = Get-ApkeDeviceInfo -AdbPath $adb -Device $resolved
            }
            catch {
                $PSCmdlet.WriteError($_)
                return
            }
        }
        $device = $deviceCache[$cacheKey]
        $deviceSerial = $device.Serial

        foreach ($package in $PackageName) {
            if (-not (Test-ApkePackageName -Name $package)) {
                Write-Error -Message "'$package' is not a valid Android package name." -Category InvalidArgument -TargetObject $package
                continue
            }

            $remotePaths = @(Get-ApkeRemotePath -AdbPath $adb -Serial $deviceSerial -PackageName $package -User $User)
            if ($remotePaths.Count -eq 0) {
                Write-Error -Message "Package '$package' is not installed on '$deviceSerial'." -Category ObjectNotFound -TargetObject $package
                continue
            }

            $detail = Get-ApkePackageDetail -AdbPath $adb -Serial $deviceSerial -PackageName $package
            $versionName = $null
            $versionCode = $null
            if ($detail) {
                $versionName = $detail.VersionName
                $versionCode = $detail.VersionCode
            }

            $folderName = 'unknown-version'
            if ($versionName -and $null -ne $versionCode) { $folderName = '{0}_{1}' -f $versionName, $versionCode }
            elseif ($versionName) { $folderName = $versionName }
            elseif ($null -ne $versionCode) { $folderName = 'code_{0}' -f $versionCode }
            $folderName = Get-ApkeSafeName -Name $folderName

            $packageDirectory = Join-Path -Path $outputRoot -ChildPath (Get-ApkeSafeName -Name $package)
            $destination = Join-Path -Path $packageDirectory -ChildPath $folderName

            if ((Test-Path -LiteralPath $destination) -and -not $Force) {
                Write-Warning -Message "$package $folderName was already extracted to '$destination'. Use -Force to extract it again."
                continue
            }

            $fileCount = $remotePaths.Count
            $target = "$package ($folderName) on $deviceSerial"
            $action = "Extract $fileCount APK file(s) to '$destination'"
            if (-not $PSCmdlet.ShouldProcess($target, $action)) { continue }

            $startedAt = Get-ApkeUtcTimestamp
            $staging = '{0}.partial-{1}' -f $destination, ([guid]::NewGuid().ToString('N').Substring(0, 8))
            $files = New-Object -TypeName System.Collections.Generic.List[object]
            $archivePath = $null

            try {
                $null = New-Item -ItemType Directory -Path $staging -Force
                $usedNames = @{}
                $index = 0

                foreach ($remotePath in $remotePaths) {
                    $index++
                    $leaf = Get-ApkeSafeName -Name ($remotePath -split '/')[-1]
                    if ($usedNames.ContainsKey($leaf.ToLowerInvariant())) { $leaf = '{0}_{1}' -f $index, $leaf }
                    $usedNames[$leaf.ToLowerInvariant()] = $true

                    Write-Progress -Activity "Extracting $package" -Status "$leaf ($index of $fileCount)" -PercentComplete ([int](100 * ($index - 1) / $fileCount))

                    $localPath = Join-Path -Path $staging -ChildPath $leaf
                    $method = Copy-ApkeRemoteFile -AdbPath $adb -Serial $deviceSerial -RemotePath $remotePath -LocalPath $localPath

                    $size = (Get-Item -LiteralPath $localPath).Length
                    $sha256 = (Get-FileHash -LiteralPath $localPath -Algorithm SHA256).Hash.ToLowerInvariant()

                    $verification = 'Skipped'
                    $deviceSha256 = $null
                    if (-not $SkipVerification) {
                        $remoteInfo = Get-ApkeRemoteFileInfo -AdbPath $adb -Serial $deviceSerial -RemotePath $remotePath
                        $deviceSha256 = $remoteInfo.Sha256
                        if ($deviceSha256) {
                            if ($deviceSha256 -ne $sha256) {
                                throw "SHA-256 mismatch for ${remotePath}: device reports $deviceSha256, local copy is $sha256."
                            }
                            $verification = 'Sha256'
                        }
                        elseif ($null -ne $remoteInfo.Size) {
                            if ($remoteInfo.Size -ne $size) {
                                throw "Size mismatch for ${remotePath}: device reports $($remoteInfo.Size) bytes, local copy is $size bytes."
                            }
                            $verification = 'Size'
                        }
                        else {
                            $verification = 'Unavailable'
                        }
                    }

                    $files.Add([pscustomobject]@{
                            fileName       = $leaf
                            devicePath     = $remotePath
                            sizeBytes      = $size
                            sha256         = $sha256
                            deviceSha256   = $deviceSha256
                            verification   = $verification
                            transferMethod = $method
                        })
                }
                Write-Progress -Activity "Extracting $package" -Completed

                $totalSize = [long]0
                foreach ($file in $files) { $totalSize += $file.sizeBytes }

                $sums = ($files | ForEach-Object { '{0}  {1}' -f $_.sha256, $_.fileName }) -join "`n"
                Write-ApkeTextFile -Path (Join-Path -Path $staging -ChildPath 'SHA256SUMS') -Value ($sums + "`n")

                $packageInfo = [ordered]@{
                    name             = $package
                    versionName      = $versionName
                    versionCode      = $versionCode
                    installer        = $null
                    isSystem         = $null
                    minSdk           = $null
                    targetSdk        = $null
                    firstInstallTime = $null
                    lastUpdateTime   = $null
                    codePath         = $null
                    androidUser      = $User
                    splitApk         = ($fileCount -gt 1)
                }
                if ($detail) {
                    $packageInfo.installer = $detail.Installer
                    $packageInfo.isSystem = $detail.IsSystem
                    $packageInfo.minSdk = $detail.MinSdk
                    $packageInfo.targetSdk = $detail.TargetSdk
                    $packageInfo.firstInstallTime = $detail.FirstInstallTime
                    $packageInfo.lastUpdateTime = $detail.LastUpdateTime
                    $packageInfo.codePath = $detail.CodePath
                }

                $manifest = [ordered]@{
                    schema           = 'apk-extractor/manifest/v1'
                    tool             = [ordered]@{ name = 'APKExtractor'; version = $script:ApkeModuleVersion }
                    startedAtUtc     = $startedAt
                    completedAtUtc   = Get-ApkeUtcTimestamp
                    case             = [ordered]@{ caseId = $caseIdValue; examiner = $examinerValue }
                    host             = $hostInfo
                    adb              = [ordered]@{ path = $adb; version = $adbVersion }
                    device           = [ordered]@{
                        serial           = $device.Serial
                        manufacturer     = $device.Manufacturer
                        model            = $device.Model
                        androidVersion   = $device.AndroidVersion
                        sdkLevel         = $device.SdkLevel
                        securityPatch    = $device.SecurityPatch
                        abi              = $device.Abi
                        buildFingerprint = $device.BuildFingerprint
                        connection       = $device.Connection
                    }
                    package          = $packageInfo
                    totalSizeBytes   = $totalSize
                    files            = $files.ToArray()
                }
                $manifestJson = ConvertTo-Json -InputObject $manifest -Depth 8
                Write-ApkeTextFile -Path (Join-Path -Path $staging -ChildPath 'manifest.json') -Value ($manifestJson + "`n")

                if (Test-Path -LiteralPath $destination) {
                    Remove-Item -LiteralPath $destination -Recurse -Force
                }
                Move-Item -LiteralPath $staging -Destination $destination
            }
            catch {
                Write-Progress -Activity "Extracting $package" -Completed
                if (Test-Path -LiteralPath $staging) {
                    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
                }
                Write-Error -Message "Failed to extract '$package': $($_.Exception.Message)" -Category ReadError -TargetObject $package
                continue
            }

            if ($Archive) {
                $archivePath = Join-Path -Path $packageDirectory -ChildPath ('{0}_{1}.zip' -f (Get-ApkeSafeName -Name $package), $folderName)
                try {
                    $items = @(Get-ChildItem -LiteralPath $destination -File | ForEach-Object { $_.FullName })
                    Compress-Archive -LiteralPath $items -DestinationPath $archivePath -Force
                }
                catch {
                    Write-Warning -Message "Extracted $package, but could not create '$archivePath': $($_.Exception.Message)"
                    $archivePath = $null
                }
            }

            $levels = @($files | ForEach-Object { $_.verification } | Select-Object -Unique)
            $overall = 'Sha256'
            foreach ($level in @('Skipped', 'Unavailable', 'Size')) {
                if ($levels -contains $level) {
                    $overall = $level
                    break
                }
            }

            $result = [pscustomobject]@{
                PackageName  = $package
                VersionName  = $versionName
                VersionCode  = $versionCode
                Serial       = $deviceSerial
                FileCount    = $files.Count
                SizeBytes    = $totalSize
                Verification = $overall
                Path         = $destination
                Manifest     = Join-Path -Path $destination -ChildPath 'manifest.json'
                Archive      = $archivePath
                Files        = $files.ToArray()
            }
            $result.PSObject.TypeNames.Insert(0, 'APKExtractor.ExportResult')
            $result
        }
    }
}
