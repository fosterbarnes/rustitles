#requires -Version 7.0
param([Alias('h')][switch]$Help, [Parameter(ValueFromRemainingArguments)][string[]]$AppArguments)
if ($Help) {
    Write-Host @'
run.ps1 [app arguments]: makes a debug build and runs it.
r or up arrow rebuilds and restarts, q quits. If the app was already open, that copy is closed once
the build works, and opened again at the end.
'@
    return
}
. "$PSScriptRoot/helpers/scriptHelper.ps1"
trap { closeOut $_; break }
. "$PSScriptRoot/helpers/buildHelper.ps1"
syncVersion
$architecture = getHostArchitecture
runApp -App (getAppPath Debug $architecture) -Arguments $AppArguments -Build {
    Write-Host "=== building $projectName $versionContents ==="
    buildApp Debug $architecture
}
closeOut -Seconds 0
