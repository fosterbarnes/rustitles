#requires -Version 7.0
param([Parameter(ValueFromRemainingArguments)][string[]]$Architecture, [Alias('h')][switch]$Help)
if ($Help) { Write-Host 'build.ps1: makes the finished app files in publish/build/, without an installer. Add x64, arm64 or all to choose. Without that it uses the kind this PC has.'; return }
. "$PSScriptRoot/core/scriptHelper.ps1"
trap { closeOut $_; break }
buildProject (selectArchitectures $Architecture)
closeOut
