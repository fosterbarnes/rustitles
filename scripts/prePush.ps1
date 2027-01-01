#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'prePush.ps1: check, build and pack in one go, for every architecture. Everything ends up in publish/. Commits and publishes nothing.'; return }
. "$PSScriptRoot/core/scriptHelper.ps1"
trap { closeOut $_; break }
runPrePush
Write-Host "`n$projectName $appVersion is ready in publish/. Next: push.ps1 to save it, or pushRelease.ps1 to release it." -ForegroundColor Green
closeOut
