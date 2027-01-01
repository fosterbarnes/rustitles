#requires -Version 7.0
param([Alias('h')][switch]$Help, [Parameter(ValueFromRemainingArguments)][string[]]$AppArguments)
if ($Help) {
    Write-Host @'
_run.ps1 [app arguments]: makes a debug build and runs it.
r or up arrow rebuilds and restarts, q quits. If the app was already open, that copy is closed once
the build works, and opened again at the end.
'@
    return
}
. "$PSScriptRoot/core/scriptHelper.ps1"
trap { closeOut $_; break }
$architecture = getHostArchitecture
runApp -App (getDebugApp $architecture) -Arguments $AppArguments -Build {
    Write-Host "=== building $projectName $appVersion ==="
    buildDebugApp $architecture
}
closeOut -Seconds 0
