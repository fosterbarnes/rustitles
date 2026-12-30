#requires -Version 7.0
param(
    [Parameter(Position=0)]$Target,
    [Parameter(ValueFromRemainingArguments)][object[]]$More,
    [Alias('h')][switch]$Help
)
if ($Help) { Write-Host 'build.ps1 [targets separated by spaces]  Build release binaries in publish/build/. Default is native. Examples: x64 arm64, Windows, Linux-x64, all.'; return }
. "$PSScriptRoot/helpers/scriptHelper.ps1"
trap { closeOut $_; break }
. "$PSScriptRoot/helpers/buildHelper.ps1"

function buildTarget($Architecture) {
    if ($IsMacOS) { runNativeCommand bash @("$PSScriptRoot/helpers/buildMac.sh") 'Mac build'; return }
    if ($IsLinux) { runNativeCommand bash @("$PSScriptRoot/helpers/buildLinux.sh") 'Linux build'; return }
    $folder = "$buildFolder/windows-$Architecture"
    $app = buildApp Release $Architecture
    deleteDir $folder
    New-Item -ItemType Directory -Path $folder | Out-Null
    Copy-Item -LiteralPath $app -Destination $folder
}

$selected = @(selectTargets $PSBoundParameters)
assertBuildTools $selected
syncVersion
foreach ($arch in localArchitectures $selected) {
    Write-Host "=== building $projectName $versionContents $arch ==="
    buildTarget $arch
}
invokeRemoteTargets $selected build
closeOut
