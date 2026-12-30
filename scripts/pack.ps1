#requires -Version 7.0
param(
    [Parameter(Position=0)]$Target,
    [Parameter(ValueFromRemainingArguments)][object[]]$More,
    [Alias('h')][switch]$Help
)
if ($Help) { Write-Host 'pack.ps1 [targets separated by spaces]  Build and package in publish/. Default is native. Examples: x64 arm64, Windows, Linux-x64, all.'; return }
. "$PSScriptRoot/helpers/scriptHelper.ps1"
trap { closeOut $_; break }
. "$PSScriptRoot/helpers/buildHelper.ps1"
. "$PSScriptRoot/helpers/packageHelper.ps1"

function packTarget($Id, $Stage, $Assets) {
    $folder = "$buildFolder/$($Id.ToLowerInvariant())"
    $arch = $Id.Split('-')[1]
    if ($IsWindows) { assertNoHomePath $folder }
    foreach ($asset in $Assets) {
        $path = "$Stage/$($asset.File)"
        switch ($asset.Kind) {
            installer {
                $name = [IO.Path]::GetFileNameWithoutExtension($asset.File)
                # An older project can have one ID per architecture, and its own install folder.
                $installerId = $appId -is [hashtable] ? $appId[$arch] : $appId
                if (!$installerId) { throw "config.ps1 has no installer ID for $arch." }
                $folderOption = $installFolder ? "/DInstallFolder=$installFolder" : @()
                runNativeCommand (getInnoSetup) @(
                    '/Q', "/O$Stage", "/DAppName=$projectName", "/DAppExeName=$exeName", "/DAppId=$installerId"
                    "/DAppVersion=$versionContents", "/DAppPublisher=$appPublisher", "/DAppURL=$appURL"
                    "/DArch=$arch", "/DOutputName=$name"
                    $folderOption; "$repoRoot/installer/installer.iss"
                ) "$arch installer"
            }
            exe { Copy-Item -LiteralPath "$folder/$exeName" -Destination $path }
            # The shell scripts package these while they build.
            { $_ -in 'zip', 'deb', 'appimage' } { Copy-Item -LiteralPath "$folder/$($asset.File)" -Destination $path }
            default { throw "Unknown package format $($asset.Kind)." }
        }
    }
}

$selected = @(selectTargets $PSBoundParameters)
assertDownloads
assertBuildTools $selected -Packaging
$local = @($selected | Where-Object { $_ -like "$(getHostPlatform)-*" })
if ($local.Count) {
    & "$PSScriptRoot/build.ps1" @local
    if ($IsWindows -and 'installer' -in $packages.Windows) {
        if (!(Test-Path -LiteralPath "$iconFolder/installer-wizard-large.png")) { makeIcons }
        if (Test-Path -LiteralPath "$PSScriptRoot/helpers/webView.ps1") {
            . "$PSScriptRoot/helpers/webView.ps1"
            prepareWindowsPackage
        }
    }
} else { syncVersion }
foreach ($id in $selected) {
    $assets = @($downloads | Where-Object Target -eq $id)
    $stage = (New-Item -ItemType Directory -Path "$publishFolder/.pack-$([guid]::NewGuid())" -Force).FullName
    $complete = $false
    try {
        if ($id -in $local) { packTarget $id $stage $assets }
        else { invokeRemoteTargets @($id) pack $stage }
        installPackagesFromStage $stage $assets
        $complete = $true
    } finally {
        if (!$complete -and (Test-Path -LiteralPath "$stage/previous") -and (Get-ChildItem -LiteralPath "$stage/previous" -File)) {
            Write-Warning "Previous files retained under $stage/previous after rollback failure."
        } else { deleteDir $stage }
    }
}
closeOut
