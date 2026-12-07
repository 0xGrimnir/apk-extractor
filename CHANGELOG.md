# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [2.0.0] - 2026-12-06

A ground-up rewrite as a cross-platform PowerShell module.

### Added

- `APKExtractor` module with `Get-AndroidDevice`, `Connect-AndroidDevice`, `Get-AndroidPackage`, `Export-AndroidApk` and `Invoke-ApkExtractor` (alias `apke`).
- Split APK support: the base APK and every split are extracted together.
- SHA-256 verification of every pulled file against the device, with a size check fallback.
- `SHA256SUMS` and `manifest.json` for every extraction (device, package, host, adb version, examiner, case ID, UTC timestamps, per-file hashes).
- Package search with wildcards, third-party/system filtering and on-demand version details.
- Interactive picker with search and range selection, plus an optional Out-GridView picker.
- Multi-device support (`-Serial`), Wi-Fi pairing and connection (Android 11+), and work profiles (`-User`).
- Automatic adb discovery (`PATH`, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, default SDK folders).
- Automatic retry through `/data/local/tmp` when a direct pull is refused.
- `-WhatIf`, `-Force`, `-Archive` and `-SkipVerification`.
- Pester test suite against a simulated adb, PSScriptAnalyzer linting, and CI on Windows (PowerShell 5.1 and 7), macOS and Linux.

### Changed

- Runs on Windows, macOS and Linux, on Windows PowerShell 5.1 and PowerShell 7+.
- No administrator rights required, and nothing is written to `C:\`. Output goes to `./apks` (or `-OutputPath`), organised by package and version.
- License changed from MIT to Apache 2.0, with a NOTICE file for attribution.
- `apke.ps1` is now a launcher for the module: no arguments starts interactive mode, package names extract directly.

### Removed

- Editing the script to set the adb location.
- The manual "authorized or unauthorized?" prompt; device state is detected and explained automatically.

## [1.0.0] - 2017-12-15

- Original `apke.ps1`: list packages, pull the selected package's APK to `C:\`.

[2.0.0]: https://github.com/0xGrimnir/apk-extractor/compare/b7223b6...v2.0.0
[1.0.0]: https://github.com/0xGrimnir/apk-extractor/tree/b7223b6
