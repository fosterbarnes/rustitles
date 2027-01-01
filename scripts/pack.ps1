#requires -Version 7.0
param([Parameter(ValueFromRemainingArguments)][string[]]$Architecture, [Alias('h')][switch]$Help)
if ($Help) { Write-Host 'pack.ps1: builds the app and makes its installer and portable zip in publish/. Add x64, arm64 or all to choose. Without that it uses the kind this PC has.'; return }
. "$PSScriptRoot/core/scriptHelper.ps1"
trap { closeOut $_; break }
packProject (selectArchitectures $Architecture)
closeOut
