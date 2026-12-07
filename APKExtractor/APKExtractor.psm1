$script:ApkeModuleVersion = '0.0.0'
if ($ExecutionContext.SessionState.Module -and $ExecutionContext.SessionState.Module.Version) {
    $script:ApkeModuleVersion = $ExecutionContext.SessionState.Module.Version.ToString()
}

foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path -Path $PSScriptRoot -ChildPath $folder
    foreach ($file in @(Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object -Property Name)) {
        . $file.FullName
    }
}

$displayProperties = @{
    'APKExtractor.Device'       = @('Serial', 'State', 'Manufacturer', 'Model', 'AndroidVersion', 'Connection')
    'APKExtractor.Package'      = @('PackageName', 'Type', 'VersionName', 'VersionCode', 'Installer')
    'APKExtractor.ExportResult' = @('PackageName', 'VersionName', 'FileCount', 'Verification', 'Path')
}
foreach ($typeName in $displayProperties.Keys) {
    Update-TypeData -TypeName $typeName -DefaultDisplayPropertySet $displayProperties[$typeName] -Force
}

Export-ModuleMember -Function @(
    'Connect-AndroidDevice'
    'Export-AndroidApk'
    'Get-AndroidDevice'
    'Get-AndroidPackage'
    'Invoke-ApkExtractor'
) -Alias @('apke')
