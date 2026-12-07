# APK Extractor

[![CI](https://github.com/0xGrimnir/apk-extractor/actions/workflows/ci.yml/badge.svg)](https://github.com/0xGrimnir/apk-extractor/actions/workflows/ci.yml)
![PowerShell 5.1 | 7+](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?logo=powershell&logoColor=white)
![Windows | macOS | Linux](https://img.shields.io/badge/platform-Windows%20%7C%20macOS%20%7C%20Linux-informational)
![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue)

Pull installed apps off an Android device over `adb`, completely and verifiably.

APK Extractor is a PowerShell module that finds the apps on a connected phone or emulator, extracts every APK that makes up each app (the base APK **and** all split APKs), checks each copy against the file on the device with SHA-256, and records what it did in a JSON manifest. It suits app security testing, malware triage, mobile forensics, and simply backing up an app you rely on.

```text
PS> Get-AndroidPackage *example* | Export-AndroidApk -CaseId IR-2026-114

PackageName     VersionName FileCount Verification Path
-----------     ----------- --------- ------------ ----
com.example.app 5.6.7               4 Sha256       C:\work\apks\com.example.app\5.6.7_1234
```

## Features

- **Complete apps, not just `base.apk`.** Modern apps from Google Play are delivered as split APKs (per-ABI, per-language, per-density). Every split is pulled, so the result can actually be reinstalled or analyzed.
- **Verified against the device.** Each file is hashed locally and compared with `sha256sum` run on the device (falling back to a size check on devices that lack it). A mismatch fails the extraction.
- **Evidence-friendly output.** Every extraction gets a `SHA256SUMS` file (checkable with `sha256sum -c`) and a `manifest.json` recording the device (model, Android version, security patch, build fingerprint), the package (version, installer, install and update times, SDK levels), the host, the adb version, the examiner and an optional case ID, with UTC start and finish times.
- **No half-finished results.** Files land in a temporary folder and are moved into place only after every file is pulled and verified.
- **Search and filter.** List third-party or system apps, match names with wildcards, and get version details on demand.
- **Pipeline-first.** `Get-AndroidPackage -Type ThirdParty | Export-AndroidApk` extracts every user-installed app in one line. `-WhatIf` shows what would happen first.
- **Interactive mode.** Run `apke` for a guided picker: search, select by number or range (`1,3,5-7`), extract.
- **Multiple devices and Wi-Fi.** Target a device with `-Serial`; pair and connect over Android 11+ Wireless debugging with `Connect-AndroidDevice`.
- **Work profiles.** `-User 10` (or any profile ID) reads apps from a secondary user or work profile.
- **Finds adb for you.** Checks `PATH`, `ANDROID_HOME`, `ANDROID_SDK_ROOT` and the default Android SDK folder on each OS. No editing the script.
- **Runs anywhere PowerShell does.** Windows PowerShell 5.1 and PowerShell 7+ on Windows, macOS and Linux. No administrator rights needed.

## Requirements

- PowerShell 5.1 (built into Windows) or [PowerShell 7+](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
- [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools) (`adb`)
- An Android device with **USB debugging** enabled: *Settings > About phone >* tap **Build number** seven times, then *Settings > System > Developer options >* **USB debugging**. Accept the *Allow USB debugging?* prompt when you connect.

## Install

Clone the repository and import the module:

```powershell
git clone https://github.com/0xGrimnir/apk-extractor.git
Import-Module ./apk-extractor/APKExtractor
```

To have it available in every session, copy the `APKExtractor` folder into a folder listed in `$env:PSModulePath` (for example `Documents\PowerShell\Modules` on Windows, or `~/.local/share/powershell/Modules` on macOS and Linux).

Or skip installing and run the launcher straight from the clone:

```powershell
./apk-extractor/apke.ps1                      # interactive
./apk-extractor/apke.ps1 com.example.app      # extract by name
```

If Windows blocks the script, run it once with `powershell -ExecutionPolicy Bypass -File .\apke.ps1`, or unblock the downloaded files with `Get-ChildItem -Recurse | Unblock-File`.

## Usage

### Interactive

```powershell
apke
```

```text
APK Extractor 2.0.0
Device: Google Pixel 8 - Android 15 (SDK 35) - 37201FDH2000XY
Reading installed packages...
412 packages installed (88 third-party, 324 system).

Search (Enter = third-party apps, * = everything, q = quit): bank
   1  com.examplebank.mobile
   2  com.examplecu.banking
Extract which? (e.g. 1,3,5-7 or all; Enter to search again): 1-2
  OK    com.examplebank.mobile 24.11.0 (61.2 MB, 5 files, verified: Sha256)
        C:\work\apks\com.examplebank.mobile\24.11.0_2411003
  OK    com.examplecu.banking 9.3.1 (38.7 MB, 4 files, verified: Sha256)
        C:\work\apks\com.examplecu.banking\9.3.1_90301
```

Add `-GridView` on Windows to choose apps in a sortable, filterable window.

### Commands

| Command | What it does |
| --- | --- |
| `Get-AndroidDevice` | Lists connected devices with manufacturer, model, Android version, security patch and connection type. Explains how to fix unauthorized, offline and permission problems. |
| `Connect-AndroidDevice` | Pairs with and connects to a device over Wi-Fi (Android 11+ Wireless debugging). |
| `Get-AndroidPackage` | Lists installed apps, filtered by name (wildcards) and type (`ThirdParty`, `System`). `-Detailed` adds version name, install and update times, SDK levels and split count. |
| `Export-AndroidApk` | Extracts and verifies apps, writing `SHA256SUMS` and `manifest.json`. Accepts names or pipeline input. |
| `Invoke-ApkExtractor` (alias `apke`) | The interactive extractor. |

Every command has full help: `Get-Help Export-AndroidApk -Full`.

### Examples

```powershell
# What's connected?
Get-AndroidDevice

# Every user-installed app, with versions
Get-AndroidPackage -Type ThirdParty -Detailed | Format-Table PackageName, VersionName, Installer, LastUpdateTime

# Extract one app
Export-AndroidApk com.example.app

# Extract every user-installed app into a case folder, record the case, and zip each one
Get-AndroidPackage -Type ThirdParty |
    Export-AndroidApk -OutputPath D:\Cases\IR-2026-114 -CaseId IR-2026-114 -Archive

# Preview without pulling anything
Get-AndroidPackage *messenger* | Export-AndroidApk -WhatIf

# Choose a device when several are connected
Export-AndroidApk com.example.app -Serial emulator-5554

# Apps in a work profile
Get-AndroidPackage -User 10 -Type ThirdParty

# Pair and connect over Wi-Fi, then extract
Connect-AndroidDevice 192.168.1.40:37115 -PairingAddress 192.168.1.40:40251 -PairingCode 482913
Export-AndroidApk com.example.app -Serial 192.168.1.40:37115
```

## Output

```text
apks/
  com.example.app/
    5.6.7_1234/
      base.apk
      split_config.arm64_v8a.apk
      split_config.en.apk
      split_config.xxhdpi.apk
      SHA256SUMS
      manifest.json
    com.example.app_5.6.7_1234.zip      (with -Archive)
```

Folders are named `<versionName>_<versionCode>`, so different versions of the same app sit side by side. Extracting a version that is already there is skipped with a warning; add `-Force` to replace it.

`manifest.json` (trimmed):

```json
{
  "schema": "apk-extractor/manifest/v1",
  "tool": { "name": "APKExtractor", "version": "2.0.0" },
  "startedAtUtc": "2026-12-06T23:41:07.118Z",
  "completedAtUtc": "2026-12-06T23:41:12.902Z",
  "case": { "caseId": "IR-2026-114", "examiner": "tjones" },
  "device": {
    "serial": "37201FDH2000XY",
    "manufacturer": "Google",
    "model": "Pixel 8",
    "androidVersion": "15",
    "sdkLevel": 35,
    "securityPatch": "2026-11-05",
    "buildFingerprint": "google/shiba/shiba:15/..."
  },
  "package": {
    "name": "com.example.app",
    "versionName": "5.6.7",
    "versionCode": 1234,
    "installer": "com.android.vending",
    "firstInstallTime": "2025-03-04 05:06:07",
    "lastUpdateTime": "2026-11-01 10:00:01",
    "splitApk": true
  },
  "files": [
    {
      "fileName": "base.apk",
      "devicePath": "/data/app/~~Zx9.../com.example.app-Qw3r.../base.apk",
      "sizeBytes": 48211337,
      "sha256": "3b1f...",
      "deviceSha256": "3b1f...",
      "verification": "Sha256",
      "transferMethod": "adb pull"
    }
  ]
}
```

To re-check an extraction later: `sha256sum -c SHA256SUMS` (Linux and macOS), or in PowerShell:

```powershell
Get-Content SHA256SUMS | ForEach-Object {
    $hash, $name = $_ -split '  ', 2
    [pscustomobject]@{ File = $name; OK = (Get-FileHash $name -Algorithm SHA256).Hash -eq $hash }
}
```

The `Verification` value on each result is the weakest check any of its files received: `Sha256` (hash matched the device), `Size` (the device has no `sha256sum`, so sizes were compared), `Unavailable` (the device could report neither), or `Skipped` (`-SkipVerification`).

## Reinstalling an extracted app

```powershell
adb install-multiple (Get-ChildItem .\apks\com.example.app\5.6.7_1234\*.apk).FullName
```

## Finding adb

APK Extractor looks for adb in this order:

1. `-AdbPath` (the executable or the folder that contains it)
2. `$env:APKE_ADB`
3. `adb` on `PATH`
4. `$env:ANDROID_HOME\platform-tools` and `$env:ANDROID_SDK_ROOT\platform-tools`
5. The default SDK folder: `%LOCALAPPDATA%\Android\Sdk\platform-tools` (Windows), `~/Library/Android/sdk/platform-tools` (macOS), `~/Android/Sdk/platform-tools` (Linux)

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Device shows as `unauthorized` | Unlock the phone and accept *Allow USB debugging?*. No prompt? Unplug, tap *Revoke USB debugging authorizations* in Developer options, run `adb kill-server`, reconnect. |
| Device shows as `offline` | Reconnect the cable (or re-enable Wireless debugging) and run `adb kill-server`. |
| `no permissions` on Linux | Install the android-udev rules (or add a udev rule for the device) and add yourself to the `plugdev` group. |
| No device listed at all | Try another cable or port (some cables are charge-only) and check that USB debugging is on. On Windows, some phones need the OEM USB driver. |
| A pull is refused | APK Extractor retries automatically by copying the file to `/data/local/tmp` first. Apps whose files are not readable by the adb shell (rare) need a rooted device. |

Run any command with `-Verbose` to see every adb call it makes.

## Development

Tests use [Pester 5](https://pester.dev) and run against a simulated adb, so no device is needed:

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser
Invoke-Pester ./tests -Output Detailed
```

Lint with [PSScriptAnalyzer](https://github.com/PowerShell/PSScriptAnalyzer):

```powershell
Invoke-ScriptAnalyzer -Path ./APKExtractor -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
```

CI runs both on Windows (PowerShell 5.1 and 7), macOS and Linux for every push and pull request.

## License

Licensed under the [Apache License 2.0](LICENSE). Copyright 2017-2026 Tyler L. Jones.

You are free to use, modify and redistribute APK Extractor, including in commercial work. Keep the [NOTICE](NOTICE) file and its attribution with any copy or derivative.
