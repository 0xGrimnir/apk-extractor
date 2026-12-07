#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.3.0' }

BeforeAll {
    $script:RepoRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:ManifestPath = Join-Path -Path (Join-Path -Path $script:RepoRoot -ChildPath 'APKExtractor') -ChildPath 'APKExtractor.psd1'

    Get-Module -Name APKExtractor | Remove-Module -Force
    Import-Module -Name $script:ManifestPath -Force

    function New-FakeAdbResult {
        param(
            [string]$StdOut = '',
            [int]$ExitCode = 0,
            [string]$StdErr = ''
        )
        [pscustomobject]@{
            ExitCode    = $ExitCode
            StdOut      = $StdOut
            StdErr      = $StdErr
            Lines       = @($StdOut -split '\r?\n' | Where-Object { $_ -ne '' })
            CommandLine = 'adb (mock)'
        }
    }

    function Get-FakeHash {
        param([string]$Text)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            (($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))) | ForEach-Object { $_.ToString('x2') }) -join ''
        }
        finally {
            $sha.Dispose()
        }
    }

    # A scripted stand-in for adb with one healthy device. Package com.example.app has a
    # base APK and one split; com.example.corrupt reports a wrong hash from the device.
    function Invoke-FakeAdb {
        param([string[]]$Arguments)

        $command = $Arguments -join ' '
        switch -Regex ($command) {
            '^version$' {
                return New-FakeAdbResult -StdOut "Android Debug Bridge version 1.0.41`nVersion 35.0.2-fake`nInstalled as /fake/adb"
            }
            '^devices -l$' {
                return New-FakeAdbResult -StdOut "List of devices attached`nFAKE123                device usb:1-1 product:fakeprod model:Fake_Phone device:fake transport_id:7`n"
            }
            '^shell getprop$' {
                return New-FakeAdbResult -StdOut ("[ro.product.manufacturer]: [Acme]`n[ro.product.model]: [Fake Phone]`n" +
                    "[ro.build.version.release]: [15]`n[ro.build.version.sdk]: [35]`n[ro.product.cpu.abi]: [arm64-v8a]")
            }
            '^shell pm list packages -f -3( |$)' {
                return New-FakeAdbResult -StdOut ("package:/data/app/~~abc==/com.example.app-xyz==/base.apk=com.example.app versionCode:1234 uid:10234 installer=com.android.vending`n" +
                    "package:/data/app/~~def==/com.example.corrupt-q==/base.apk=com.example.corrupt uid:10235")
            }
            '^shell pm list packages -f( |$)' {
                return New-FakeAdbResult -StdOut ("package:/data/app/~~abc==/com.example.app-xyz==/base.apk=com.example.app versionCode:1234 uid:10234 installer=com.android.vending`n" +
                    "package:/data/app/~~def==/com.example.corrupt-q==/base.apk=com.example.corrupt uid:10235`n" +
                    "package:/system/app/Chrome/Chrome.apk=com.android.chrome versionCode:5 uid:10100 installer=null")
            }
            '^shell pm path com\.example\.app$' {
                return New-FakeAdbResult -StdOut ("package:/data/app/~~abc==/com.example.app-xyz==/split_config.arm64_v8a.apk`n" +
                    "package:/data/app/~~abc==/com.example.app-xyz==/base.apk")
            }
            '^shell pm path com\.example\.corrupt$' {
                return New-FakeAdbResult -StdOut 'package:/data/app/~~def==/com.example.corrupt-q==/base.apk'
            }
            '^shell pm path com\.android\.chrome$' {
                return New-FakeAdbResult -StdOut 'package:/system/app/Chrome/Chrome.apk'
            }
            '^shell pm path ' {
                return New-FakeAdbResult -ExitCode 1
            }
            '^shell dumpsys package com\.example\.app$' {
                return New-FakeAdbResult -StdOut (@(
                        'Packages:'
                        '  Package [com.example.app] (a1b2c3):'
                        '    userId=10234'
                        '    codePath=/data/app/~~abc==/com.example.app-xyz=='
                        '    versionCode=1234 minSdk=26 targetSdk=34'
                        '    versionName=5.6.7'
                        '    pkgFlags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ALLOW_BACKUP ]'
                        '    firstInstallTime=2025-03-04 05:06:07'
                        '    lastUpdateTime=2026-11-01 10:00:01'
                        '    installerPackageName=com.android.vending'
                    ) -join "`n")
            }
            '^shell dumpsys package ' {
                return New-FakeAdbResult
            }
            '^pull ' {
                Set-Content -LiteralPath $Arguments[2] -Value ('fake:' + $Arguments[1]) -NoNewline
                return New-FakeAdbResult -StdOut '1 file pulled, 0 skipped.'
            }
            "^shell sha256sum '(?<path>[^']+)'" {
                $path = $Matches['path']
                $content = 'fake:' + $path
                $hash = Get-FakeHash -Text $content
                if ($path -like '*corrupt*') { $hash = '0' * 64 }
                $size = [System.Text.Encoding]::UTF8.GetByteCount($content)
                return New-FakeAdbResult -StdOut "$hash  $path`nAPKE_SIZE=$size"
            }
            default {
                throw "Unexpected adb call: $command"
            }
        }
    }
}

Describe 'Module' {
    It 'has a valid manifest' {
        { Test-ModuleManifest -Path $script:ManifestPath -ErrorAction Stop } | Should -Not -Throw
    }

    It 'exports exactly the public commands' {
        $exported = (Get-Module -Name APKExtractor).ExportedFunctions.Keys | Sort-Object
        $exported | Should -Be @('Connect-AndroidDevice', 'Export-AndroidApk', 'Get-AndroidDevice', 'Get-AndroidPackage', 'Invoke-ApkExtractor')
    }

    It 'exports the apke alias' {
        (Get-Module -Name APKExtractor).ExportedAliases.Keys | Should -Contain 'apke'
    }

    It 'documents <Name> with a synopsis and examples' -TestCases @(
        @{ Name = 'Connect-AndroidDevice' }
        @{ Name = 'Export-AndroidApk' }
        @{ Name = 'Get-AndroidDevice' }
        @{ Name = 'Get-AndroidPackage' }
        @{ Name = 'Invoke-ApkExtractor' }
    ) {
        $help = Get-Help -Name $Name -Full
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Synopsis | Should -Not -BeLike "$Name *"
        @($help.Examples.Example).Count | Should -BeGreaterThan 0
    }

    It 'keeps every PowerShell source file ASCII-only (Windows PowerShell 5.1 reads BOM-less files as ANSI)' {
        $files = Get-ChildItem -Path $script:RepoRoot -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
            Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' }
        foreach ($file in $files) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $nonAscii = @($bytes | Where-Object { $_ -gt 127 })
            $nonAscii.Count | Should -Be 0 -Because "$($file.Name) should be ASCII-only"
        }
    }
}

Describe 'ConvertTo-ApkeQuotedArgument' {
    It 'quotes <Value> as <Expected>' -TestCases @(
        @{ Value = 'simple'; Expected = 'simple' }
        @{ Value = ''; Expected = '""' }
        @{ Value = 'has space'; Expected = '"has space"' }
        @{ Value = 'C:\Program Files\x\'; Expected = '"C:\Program Files\x\\"' }
        @{ Value = 'say "hi"'; Expected = '"say \"hi\""' }
        @{ Value = 'a\"b'; Expected = '"a\\\"b"' }
    ) {
        InModuleScope -ModuleName APKExtractor -Parameters @{ Value = $Value; Expected = $Expected } {
            param($Value, $Expected)
            ConvertTo-ApkeQuotedArgument -Argument $Value | Should -BeExactly $Expected
        }
    }
}

Describe 'ConvertFrom-ApkeSelection' {
    It 'parses <Text> (max <Max>)' -TestCases @(
        @{ Text = '1,3,5-7'; Max = 10; Expected = @(1, 3, 5, 6, 7) }
        @{ Text = 'all'; Max = 3; Expected = @(1, 2, 3) }
        @{ Text = '7-5'; Max = 10; Expected = @(5, 6, 7) }
        @{ Text = '2, 2 1'; Max = 5; Expected = @(2, 1) }
    ) {
        InModuleScope -ModuleName APKExtractor -Parameters @{ Text = $Text; Max = $Max; Expected = $Expected } {
            param($Text, $Max, $Expected)
            $result = @(ConvertFrom-ApkeSelection -InputString $Text -Maximum $Max)
            $result | Should -Be $Expected
        }
    }

    It 'returns nothing for an empty answer' {
        InModuleScope -ModuleName APKExtractor {
            @(ConvertFrom-ApkeSelection -InputString '  ' -Maximum 5).Count | Should -Be 0
        }
    }

    It 'rejects <Text>' -TestCases @(
        @{ Text = '11' }
        @{ Text = '0' }
        @{ Text = 'abc' }
        @{ Text = '2-99' }
    ) {
        InModuleScope -ModuleName APKExtractor -Parameters @{ Text = $Text } {
            param($Text)
            { ConvertFrom-ApkeSelection -InputString $Text -Maximum 10 } | Should -Throw
        }
    }
}

Describe 'Get-ApkeSafeName' {
    It 'turns <Value> into <Expected>' -TestCases @(
        @{ Value = 'com.example.app'; Expected = 'com.example.app' }
        @{ Value = '1.0 beta/2'; Expected = '1.0 beta_2' }
        @{ Value = 'a:b*c?'; Expected = 'a_b_c_' }
        @{ Value = 'CON'; Expected = '_CON' }
        @{ Value = 'trailing.'; Expected = 'trailing' }
        @{ Value = ''; Expected = '_' }
    ) {
        InModuleScope -ModuleName APKExtractor -Parameters @{ Value = $Value; Expected = $Expected } {
            param($Value, $Expected)
            Get-ApkeSafeName -Name $Value | Should -BeExactly $Expected
        }
    }
}

Describe 'Parsers' {
    It 'parses adb devices -l output' {
        InModuleScope -ModuleName APKExtractor {
            $lines = @(
                '* daemon not running; starting now at tcp:5037'
                '* daemon started successfully'
                'List of devices attached'
                'R58M12345ABC           device usb:1-1 product:beyond1qltesq model:SM_G973U device:beyond1q transport_id:1'
                'emulator-5554          unauthorized transport_id:2'
                '192.168.1.40:37115     device product:panther model:Pixel_7 device:panther transport_id:3'
                '0123456789ABCDEF       no permissions (missing udev rules? user is in the plugdev group) usb:1-2 transport_id:4'
            )
            $devices = @(ConvertFrom-ApkeDeviceList -Line $lines)

            $devices.Count | Should -Be 4
            $devices[0].Serial | Should -Be 'R58M12345ABC'
            $devices[0].State | Should -Be 'device'
            $devices[0].Model | Should -Be 'SM G973U'
            $devices[0].TransportId | Should -Be 1
            $devices[0].Connection | Should -Be 'USB'
            $devices[1].State | Should -Be 'unauthorized'
            $devices[1].Connection | Should -Be 'Emulator'
            $devices[2].Connection | Should -Be 'Network'
            $devices[2].Model | Should -Be 'Pixel 7'
            $devices[3].State | Should -Be 'no permissions'
        }
    }

    It 'parses getprop output' {
        InModuleScope -ModuleName APKExtractor {
            $props = ConvertFrom-ApkeGetprop -Line @('[ro.product.model]: [Pixel 8 Pro]', '[ro.build.version.sdk]: [35]', 'junk')
            $props['ro.product.model'] | Should -Be 'Pixel 8 Pro'
            $props['ro.build.version.sdk'] | Should -Be '35'
            $props.Count | Should -Be 2
        }
    }

    It 'parses pm list packages output, including paths that contain = signs' {
        InModuleScope -ModuleName APKExtractor {
            $lines = @(
                'package:/data/app/~~Zx9_aB-c==/com.example.app-Qw3r==/base.apk=com.example.app versionCode:1234 uid:10234 installer=com.android.vending'
                'package:/system/app/Chrome/Chrome.apk=com.android.chrome versionCode:5 uid:10100 installer=null'
                'package:com.bare.name'
                'not a package line'
            )
            $packages = @(ConvertFrom-ApkePackageList -Line $lines)

            $packages.Count | Should -Be 3
            $packages[0].PackageName | Should -Be 'com.example.app'
            $packages[0].ApkPath | Should -Be '/data/app/~~Zx9_aB-c==/com.example.app-Qw3r==/base.apk'
            $packages[0].VersionCode | Should -Be 1234
            $packages[0].Uid | Should -Be 10234
            $packages[0].Installer | Should -Be 'com.android.vending'
            $packages[1].Installer | Should -BeNullOrEmpty
            $packages[2].PackageName | Should -Be 'com.bare.name'
            $packages[2].ApkPath | Should -BeNullOrEmpty
        }
    }

    It 'parses the active package block from dumpsys, ignoring hidden system packages' {
        InModuleScope -ModuleName APKExtractor {
            $lines = @(
                'Activity Resolver Table:'
                '  Non-Data Actions:'
                '      android.intent.action.MAIN:'
                '        1a2b com.example.app/.MainActivity filter 3c4d'
                'Packages:'
                '  Package [com.example.app] (a1b2c3):'
                '    userId=10234'
                '    codePath=/data/app/~~abc==/com.example.app-xyz=='
                '    versionCode=1234 minSdk=26 targetSdk=34'
                '    versionName=5.6.7'
                '    pkgFlags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ALLOW_BACKUP ]'
                '    firstInstallTime=2025-03-04 05:06:07'
                '    lastUpdateTime=2026-11-01 10:00:01'
                '    installerPackageName=com.android.vending'
                'Hidden system packages:'
                '  Package [com.example.app] (zzz):'
                '    versionCode=1 minSdk=21 targetSdk=21'
                '    versionName=0.1'
            )
            $detail = ConvertFrom-ApkeDumpsysOutput -Line $lines -PackageName 'com.example.app'

            $detail.VersionName | Should -Be '5.6.7'
            $detail.VersionCode | Should -Be 1234
            $detail.MinSdk | Should -Be 26
            $detail.TargetSdk | Should -Be 34
            $detail.FirstInstallTime | Should -Be '2025-03-04 05:06:07'
            $detail.LastUpdateTime | Should -Be '2026-11-01 10:00:01'
            $detail.Installer | Should -Be 'com.android.vending'
            $detail.CodePath | Should -Be '/data/app/~~abc==/com.example.app-xyz=='
            $detail.IsSystem | Should -BeFalse
        }
    }

    It 'flags system packages from pkgFlags' {
        InModuleScope -ModuleName APKExtractor {
            $lines = @('Packages:', '  Package [android] (1):', '    pkgFlags=[ SYSTEM HAS_CODE PERSISTENT ]')
            (ConvertFrom-ApkeDumpsysOutput -Line $lines -PackageName 'android').IsSystem | Should -BeTrue
        }
    }

    It 'returns nothing when the package is absent from dumpsys' {
        InModuleScope -ModuleName APKExtractor {
            ConvertFrom-ApkeDumpsysOutput -Line @('Packages:') -PackageName 'com.missing' | Should -BeNullOrEmpty
        }
    }

    It 'recognises pm errors from old Android versions that always exit 0' {
        InModuleScope -ModuleName APKExtractor {
            $bad = [pscustomobject]@{ ExitCode = 0; StdOut = "Error: Unknown option: --show-versioncode`n"; StdErr = '' }
            $good = [pscustomobject]@{ ExitCode = 0; StdOut = "package:com.example.app`n"; StdErr = '' }
            Test-ApkePmError -Result $bad | Should -BeTrue
            Test-ApkePmError -Result $good | Should -BeFalse
        }
    }

    It 'validates package names' -TestCases @(
        @{ Name = 'com.example.app'; Valid = $true }
        @{ Name = 'android'; Valid = $true }
        @{ Name = 'com.example_1.App2'; Valid = $true }
        @{ Name = 'com.example;reboot'; Valid = $false }
        @{ Name = "com.example'app"; Valid = $false }
        @{ Name = '../etc'; Valid = $false }
        @{ Name = ''; Valid = $false }
    ) {
        InModuleScope -ModuleName APKExtractor -Parameters @{ Name = $Name; Valid = $Valid } {
            param($Name, $Valid)
            Test-ApkePackageName -Name $Name | Should -Be $Valid
        }
    }
}

Describe 'Resolve-AdbPath' {
    It 'accepts the folder that contains adb' {
        $exeName = 'adb'
        if ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows) { $exeName = 'adb.exe' }
        $folder = Join-Path -Path $TestDrive -ChildPath 'platform-tools'
        $null = New-Item -ItemType Directory -Path $folder -Force
        $exe = Join-Path -Path $folder -ChildPath $exeName
        Set-Content -LiteralPath $exe -Value 'fake'

        InModuleScope -ModuleName APKExtractor -Parameters @{ Folder = $folder; Exe = $exe } {
            param($Folder, $Exe)
            Resolve-AdbPath -AdbPath $Folder | Should -Be (Resolve-Path -LiteralPath $Exe).ProviderPath
        }
    }

    It 'fails clearly when an explicit path does not exist' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'nope'
        InModuleScope -ModuleName APKExtractor -Parameters @{ Missing = $missing } {
            param($Missing)
            { Resolve-AdbPath -AdbPath $Missing } | Should -Throw '*adb was not found*'
        }
    }
}

Describe 'Resolve-ApkeDevice' {
    It 'requires -Serial when several devices are ready' {
        Mock -ModuleName APKExtractor Get-ApkeDeviceList {
            [pscustomobject]@{ Serial = 'A1'; State = 'device'; Model = 'One' }
            [pscustomobject]@{ Serial = 'B2'; State = 'device'; Model = 'Two' }
        }
        InModuleScope -ModuleName APKExtractor {
            { Resolve-ApkeDevice -AdbPath 'adb' } | Should -Throw '*More than one device*'
            (Resolve-ApkeDevice -AdbPath 'adb' -Serial 'B2').Serial | Should -Be 'B2'
        }
    }

    It 'explains how to authorize an unauthorized device' {
        Mock -ModuleName APKExtractor Get-ApkeDeviceList {
            [pscustomobject]@{ Serial = 'U1'; State = 'unauthorized'; Model = $null }
        }
        InModuleScope -ModuleName APKExtractor {
            { Resolve-ApkeDevice -AdbPath 'adb' } | Should -Throw '*Allow USB debugging*'
        }
    }

    It 'explains how to connect when no device is present' {
        Mock -ModuleName APKExtractor Get-ApkeDeviceList { }
        InModuleScope -ModuleName APKExtractor {
            { Resolve-ApkeDevice -AdbPath 'adb' } | Should -Throw '*No Android device detected*'
        }
    }
}

Describe 'Commands against a simulated device' {
    BeforeAll {
        Mock -ModuleName APKExtractor Resolve-AdbPath { 'fake-adb' }
        Mock -ModuleName APKExtractor Invoke-Adb { Invoke-FakeAdb -Arguments $Arguments }
    }

    Context 'Get-AndroidDevice' {
        It 'returns the device with details from getprop' {
            $device = @(Get-AndroidDevice)
            $device.Count | Should -Be 1
            $device[0].Serial | Should -Be 'FAKE123'
            $device[0].Manufacturer | Should -Be 'Acme'
            $device[0].Model | Should -Be 'Fake Phone'
            $device[0].AndroidVersion | Should -Be '15'
            $device[0].SdkLevel | Should -Be 35
            $device[0].PSObject.TypeNames[0] | Should -Be 'APKExtractor.Device'
        }

        It 'reports an unknown serial as an error' {
            $null = Get-AndroidDevice -Serial 'NOPE' -ErrorVariable failures -ErrorAction SilentlyContinue
            $failures.Count | Should -Be 1
        }
    }

    Context 'Get-AndroidPackage' {
        It 'labels third-party and system packages' {
            $packages = @(Get-AndroidPackage)
            $packages.Count | Should -Be 3
            ($packages | Where-Object PackageName -EQ 'com.example.app').Type | Should -Be 'ThirdParty'
            ($packages | Where-Object PackageName -EQ 'com.android.chrome').Type | Should -Be 'System'
        }

        It 'filters by type' {
            $packages = @(Get-AndroidPackage -Type ThirdParty)
            $packages.Count | Should -Be 2
            $packages.Type | Should -Not -Contain 'System'
        }

        It 'filters by wildcard' {
            $packages = @(Get-AndroidPackage -Name '*chrome*')
            $packages.Count | Should -Be 1
            $packages[0].PackageName | Should -Be 'com.android.chrome'
        }

        It 'reports an exact name that is not installed' {
            $null = Get-AndroidPackage -Name 'com.not.there' -ErrorVariable failures -ErrorAction SilentlyContinue
            $failures.Count | Should -Be 1
        }

        It 'adds version details and split count with -Detailed' {
            $package = Get-AndroidPackage -Name 'com.example.app' -Detailed
            $package.VersionName | Should -Be '5.6.7'
            $package.MinSdk | Should -Be 26
            $package.SplitCount | Should -Be 1
            $package.FirstInstallTime | Should -Be '2025-03-04 05:06:07'
        }
    }

    Context 'Export-AndroidApk' {
        BeforeEach {
            $script:Out = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        }

        It 'extracts the base and split APKs and verifies them against the device' {
            $result = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -CaseId 'CASE-1' -Examiner 'tester'

            $result.FileCount | Should -Be 2
            $result.Verification | Should -Be 'Sha256'
            $result.VersionName | Should -Be '5.6.7'
            $result.VersionCode | Should -Be 1234
            (Split-Path -Path $result.Path -Leaf) | Should -Be '5.6.7_1234'
            (Split-Path -Path (Split-Path -Path $result.Path -Parent) -Leaf) | Should -Be 'com.example.app'
            Test-Path -LiteralPath (Join-Path -Path $result.Path -ChildPath 'base.apk') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path -Path $result.Path -ChildPath 'split_config.arm64_v8a.apk') | Should -BeTrue
            $result.Files[0].fileName | Should -Be 'base.apk'
        }

        It 'writes a manifest and SHA256SUMS that match the files on disk' {
            $result = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -CaseId 'CASE-1' -Examiner 'tester'

            $manifest = Get-Content -LiteralPath $result.Manifest -Raw | ConvertFrom-Json
            $manifest.schema | Should -Be 'apk-extractor/manifest/v1'
            $manifest.case.caseId | Should -Be 'CASE-1'
            $manifest.case.examiner | Should -Be 'tester'
            $manifest.device.serial | Should -Be 'FAKE123'
            $manifest.device.manufacturer | Should -Be 'Acme'
            $manifest.package.name | Should -Be 'com.example.app'
            $manifest.package.installer | Should -Be 'com.android.vending'
            $manifest.package.splitApk | Should -BeTrue
            @($manifest.files).Count | Should -Be 2

            foreach ($file in $manifest.files) {
                $local = Join-Path -Path $result.Path -ChildPath $file.fileName
                $file.sha256 | Should -Be (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant()
                $file.deviceSha256 | Should -Be $file.sha256
                $file.verification | Should -Be 'Sha256'
            }

            $sums = @(Get-Content -LiteralPath (Join-Path -Path $result.Path -ChildPath 'SHA256SUMS'))
            $sums.Count | Should -Be 2
            $sums | ForEach-Object { $_ | Should -Match '^[0-9a-f]{64}  \S+\.apk$' }
        }

        It 'leaves no temporary folders behind' {
            $result = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out
            $parent = Split-Path -Path $result.Path -Parent
            @(Get-ChildItem -LiteralPath $parent -Directory | Where-Object Name -Like '*.partial-*').Count | Should -Be 0
        }

        It 'skips a version that was already extracted unless -Force is used' {
            $null = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out

            $again = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -WarningVariable warnings -WarningAction SilentlyContinue
            $again | Should -BeNullOrEmpty
            $warnings.Count | Should -Be 1

            $forced = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -Force
            $forced.FileCount | Should -Be 2
        }

        It 'rejects a copy whose hash does not match the device and keeps nothing' {
            $null = Export-AndroidApk -PackageName 'com.example.corrupt' -OutputPath $script:Out -ErrorVariable failures -ErrorAction SilentlyContinue

            # -ErrorVariable also collects the internal error that was caught and reported; check the reported one.
            $reported = @($failures | Where-Object { $_.Exception.Message -like 'Failed to extract*' })
            $reported.Count | Should -Be 1
            $reported[0].Exception.Message | Should -BeLike '*SHA-256 mismatch*'
            $packageFolder = Join-Path -Path $script:Out -ChildPath 'com.example.corrupt'
            @(Get-ChildItem -LiteralPath $packageFolder -ErrorAction SilentlyContinue).Count | Should -Be 0
        }

        It 'can skip verification' {
            $result = Export-AndroidApk -PackageName 'com.example.corrupt' -OutputPath $script:Out -SkipVerification
            $result.Verification | Should -Be 'Skipped'
            (Split-Path -Path $result.Path -Leaf) | Should -Be 'unknown-version'
        }

        It 'reports a package that is not installed' {
            $null = Export-AndroidApk -PackageName 'com.not.there' -OutputPath $script:Out -ErrorVariable failures -ErrorAction SilentlyContinue
            $failures.Count | Should -Be 1
            $failures[0].Exception.Message | Should -BeLike '*not installed*'
        }

        It 'refuses an invalid package name without touching the device shell' {
            $null = Export-AndroidApk -PackageName 'com.example;reboot' -OutputPath $script:Out -ErrorVariable failures -ErrorAction SilentlyContinue
            $failures.Count | Should -Be 1
            Should -Invoke -CommandName Invoke-Adb -ModuleName APKExtractor -Times 0 -Exactly -ParameterFilter { ($Arguments -join ' ') -like '*reboot*' }
        }

        It 'does nothing with -WhatIf' {
            $result = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -WhatIf
            $result | Should -BeNullOrEmpty
            Test-Path -LiteralPath $script:Out | Should -BeFalse
            Should -Invoke -CommandName Invoke-Adb -ModuleName APKExtractor -Times 0 -Exactly -ParameterFilter { $Arguments[0] -eq 'pull' } -Scope It
        }

        It 'accepts packages from Get-AndroidPackage on the pipeline' {
            $results = @(Get-AndroidPackage -Name 'com.example.app' | Export-AndroidApk -OutputPath $script:Out)
            $results.Count | Should -Be 1
            $results[0].PackageName | Should -Be 'com.example.app'
        }

        It 'writes a zip archive with -Archive' {
            $result = Export-AndroidApk -PackageName 'com.example.app' -OutputPath $script:Out -Archive
            $result.Archive | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath $result.Archive | Should -BeTrue
        }
    }
}
