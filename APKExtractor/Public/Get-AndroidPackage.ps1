function Get-AndroidPackage {
    <#
    .SYNOPSIS
        Lists the apps installed on an Android device.

    .DESCRIPTION
        Returns one object per installed package, marked as ThirdParty (installed by the
        user or an app store) or System. Use -Detailed to add version name, install and
        update times, SDK levels, and the number of split APKs (slower: one extra query
        per package).

    .PARAMETER Name
        Package names to return. Wildcards are supported, e.g. '*whatsapp*'. Defaults to all.

    .PARAMETER Type
        All (default), ThirdParty, or System.

    .PARAMETER Serial
        Device serial. Required only when more than one device is connected.

    .PARAMETER User
        Android user (profile) ID, e.g. 10 for a work profile. Defaults to the current user.

    .PARAMETER Detailed
        Also query version name, install/update times, SDK levels and split count.

    .PARAMETER AdbPath
        Path to adb (or the folder containing it). By default adb is found automatically.

    .EXAMPLE
        Get-AndroidPackage -Type ThirdParty

        Lists every app the user installed.

    .EXAMPLE
        Get-AndroidPackage *signal* -Detailed | Format-List

        Shows full details for any package whose name contains 'signal'.

    .EXAMPLE
        Get-AndroidPackage -Type ThirdParty | Export-AndroidApk -OutputPath .\evidence

        Extracts every user-installed app.
    #>
    [CmdletBinding()]
    [OutputType('APKExtractor.Package')]
    param(
        [Parameter(Position = 0)]
        [SupportsWildcards()]
        [Alias('PackageName')]
        [string[]]$Name = '*',

        [ValidateSet('All', 'ThirdParty', 'System')]
        [string]$Type = 'All',

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$Serial,

        [Nullable[int]]$User,

        [switch]$Detailed,

        [string]$AdbPath
    )

    begin {
        $adb = Resolve-AdbPath -AdbPath $AdbPath
    }

    process {
        try {
            $device = Resolve-ApkeDevice -AdbPath $adb -Serial $Serial
        }
        catch {
            $PSCmdlet.WriteError($_)
            return
        }
        $deviceSerial = $device.Serial

        $entries = @(Get-ApkePackageList -AdbPath $adb -Serial $deviceSerial -Type $Type -User $User)

        $thirdParty = @{}
        if ($Type -eq 'All') {
            foreach ($entry in (Get-ApkePackageList -AdbPath $adb -Serial $deviceSerial -Type ThirdParty -User $User)) {
                $thirdParty[$entry.PackageName] = $true
            }
        }

        $selected = @($entries | Where-Object {
                $packageName = $_.PackageName
                foreach ($pattern in $Name) {
                    if ($packageName -like $pattern) { return $true }
                }
                return $false
            } | Sort-Object -Property PackageName)

        foreach ($pattern in $Name) {
            if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($pattern)) { continue }
            if (-not ($selected | Where-Object { $_.PackageName -eq $pattern })) {
                Write-Error -Message "Package '$pattern' is not installed on '$deviceSerial'." -Category ObjectNotFound -TargetObject $pattern
            }
        }

        $index = 0
        foreach ($entry in $selected) {
            $index++

            $kind = $Type
            if ($Type -eq 'All') {
                if ($thirdParty.ContainsKey($entry.PackageName)) { $kind = 'ThirdParty' } else { $kind = 'System' }
            }

            $package = [pscustomobject]@{
                PackageName      = $entry.PackageName
                Type             = $kind
                VersionName      = $null
                VersionCode      = $entry.VersionCode
                Installer        = $entry.Installer
                Uid              = $entry.Uid
                ApkPath          = $entry.ApkPath
                SplitCount       = $null
                FirstInstallTime = $null
                LastUpdateTime   = $null
                MinSdk           = $null
                TargetSdk        = $null
                Serial           = $deviceSerial
            }

            if ($Detailed) {
                Write-Progress -Activity 'Reading package details' -Status $entry.PackageName -PercentComplete ([int](100 * ($index - 1) / $selected.Count))

                $detail = Get-ApkePackageDetail -AdbPath $adb -Serial $deviceSerial -PackageName $entry.PackageName
                if ($detail) {
                    $package.VersionName = $detail.VersionName
                    if ($null -ne $detail.VersionCode) { $package.VersionCode = $detail.VersionCode }
                    if (-not $package.Installer) { $package.Installer = $detail.Installer }
                    $package.FirstInstallTime = $detail.FirstInstallTime
                    $package.LastUpdateTime = $detail.LastUpdateTime
                    $package.MinSdk = $detail.MinSdk
                    $package.TargetSdk = $detail.TargetSdk
                }

                $paths = @(Get-ApkeRemotePath -AdbPath $adb -Serial $deviceSerial -PackageName $entry.PackageName -User $User)
                if ($paths.Count -gt 0) {
                    $package.SplitCount = $paths.Count - 1
                    if (-not $package.ApkPath) { $package.ApkPath = $paths[0] }
                }
            }

            $package.PSObject.TypeNames.Insert(0, 'APKExtractor.Package')
            $package
        }

        if ($Detailed) { Write-Progress -Activity 'Reading package details' -Completed }
    }
}
