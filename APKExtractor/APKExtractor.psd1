@{
    RootModule           = 'APKExtractor.psm1'
    ModuleVersion        = '2.0.0'
    GUID                 = 'f7bdd3e0-37e6-40c8-b3ca-6894bf45fd35'
    Author               = 'Tyler L. Jones'
    Copyright            = '(c) 2017-2026 Tyler L. Jones. Licensed under the Apache License 2.0.'
    Description          = 'Extract installed apps (including split APKs) from Android devices over adb, with SHA-256 verification against the device and a JSON manifest for every extraction. Works on Windows, macOS and Linux.'
    CompatiblePSEditions = @('Desktop', 'Core')
    PowerShellVersion    = '5.1'

    FunctionsToExport    = @(
        'Connect-AndroidDevice'
        'Export-AndroidApk'
        'Get-AndroidDevice'
        'Get-AndroidPackage'
        'Invoke-ApkExtractor'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @('apke')

    PrivateData          = @{
        PSData = @{
            Tags         = @('Android', 'APK', 'adb', 'DFIR', 'Forensics', 'MobileSecurity', 'ReverseEngineering', 'Windows', 'Linux', 'MacOS')
            LicenseUri   = 'https://github.com/0xGrimnir/apk-extractor/blob/master/LICENSE'
            ProjectUri   = 'https://github.com/0xGrimnir/apk-extractor'
            ReleaseNotes = 'https://github.com/0xGrimnir/apk-extractor/blob/master/CHANGELOG.md'
        }
    }
}
