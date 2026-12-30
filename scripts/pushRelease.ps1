#requires -Version 7.0
# Publishes a release. The same in every project.
param([switch]$Plan, [Alias('n')][switch]$DryRun, [switch]$Agent, [string]$AmendCommit, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host @'
pushRelease.ps1 -Plan: check prerequisites and show previous release and targets before bumping.
pushRelease.ps1 [-DryRun]: builds the pushed commit and publishes it as a GitHub release.
Run bump.ps1, check.ps1 all -RefreshReadme and push.ps1 first, and write the public notes in release.md.
The files go up as a draft, are verified, then published. Repeat it to resume. -DryRun only checks.
agentPush.ps1 -Release runs the checks and commits too.
'@
    return
}
. "$PSScriptRoot/helpers/scriptHelper.ps1"
if ($projectType -ne 'Published') { throw 'Only Published projects can publish GitHub releases.' }
. "$PSScriptRoot/helpers/releaseHelper.ps1"
. "$PSScriptRoot/helpers/buildHelper.ps1"
trap { closeOut $_; break }
assertIgnored
assertReleaseTargets
if (!$Plan) { assertVersion }

$branch = getPushBranch
$remote = getRemoteHead $branch
if (-not $remote) { throw "GitHub has no $branch branch yet. Push without a release first." }
$head = invokeGit rev-parse HEAD
assertAncestor $remote
if ($Plan) {
    if (Test-Path -LiteralPath $stateFile) { throw 'Resume the pending release before preparing another.' }
    assertBuildTools -Packaging
    getReleasePlan
    return
}
$dirty = [bool](invokeGit --no-optional-locks status --porcelain)
if (-not $Agent -and ($dirty -or $remote -cne $head -or $AmendCommit)) { throw 'Commit and push your changes before releasing.' }

# Only the state file ties a tag or draft to this release. Git and GitHub show how far it got.
$resuming = Test-Path -LiteralPath $stateFile
$amend = [bool]$AmendCommit
if ($resuming) {
    $state = [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json -AsHashtable
    if ($state.repository -cne $ghRepo -or $state.projectType -cne $projectType) {
        throw 'The pending release belongs to another repository or project type.'
    }
    if ($state.version -cne $versionContents -or $state.branch -cne $branch -or $state.commit -cne $head) {
        throw 'releaseState.json does not match this checkout. Look at the pending release.'
    }
    if ($dirty -and -not $amend) { throw 'There are new changes on top of the pending release. Look at them before continuing.' }
}

if ((github user).login -cne $appPublisher) { throw "Sign in to GitHub CLI as $appPublisher." }
$all = getReleases
$item = @($all | Where-Object tag_name -CEQ $tag)
if ($item.Count -gt 1) { throw "GitHub has several releases for $tag." }
$item = $item[0]
if ($item) {
    if (-not $resuming) { throw "GitHub already has a release or draft for $tag." }
    assertOwned $item
} elseif ($resuming -and $state.draftId) { throw 'The recorded draft is missing from GitHub.' }
$previous = $resuming ? $state.previousTag : (getPreviousTag $all)
if ($previous) {
    $previousCommit = getRemoteTag $previous
    if (-not $previousCommit -or $previous -ceq $tag) { throw "Cannot compare with the previous release '$previous'." }
    assertAncestor $previousCommit
}

$tagged = getRemoteTag $tag
# Only a release commit made here, that never got a build or left this PC, may be replaced.
if ($amend -and (-not $dirty -or -not $resuming -or -not $state.canAmend -or $state.commit -cne $AmendCommit -or
        $remote -ceq $head -or $tagged -or $item)) {
    throw 'Only an unpushed release commit whose build failed can be amended, and there has to be a fix.'
}
$linked = (getReadme) -ceq [IO.File]::ReadAllText($readme)
if (-not $Agent -and -not $linked) { throw 'The README buttons are for another version. Run check.ps1 all -RefreshReadme and push that.' }
$needsCommit = $amend -or ($Agent -and -not $resuming -and ($dirty -or -not $linked))
if ($tagged -and ($tagged -cne $head -or $needsCommit)) { throw "The tag $tag already exists on another commit." }
if ($item -and -not $tagged) { throw "The tag $tag is missing from GitHub." }

$notes = $needsCommit ? (readCommit) : $null
if ($needsCommit -and -not $amend -and -not $notes) { throw 'Missing commit.md.' }
$notes ??= @{ Subject = invokeGit log -1 --format=%s; Body = (invokeGit log -1 --format=%b) -join "`n" }
if ($Agent) {
    assertSubject $notes.Subject -Release
    if ("$previous" -match "^v$versionPattern$" -and (getVersionOrder $versionContents) -le (getVersionOrder $previous)) {
        throw "A release needs a version newer than $previous. Run bump.ps1."
    }
}
$codename = $notes.Subject -cmatch "^$([regex]::Escape($tag)) ([a-z]+[A-Z][a-z]+)(?= |$)" ? $Matches[1] : ''
if ($resuming -and $state.codename -cne $codename) { throw "The codename has to stay $($state.codename)." }
$title = "$projectName $tag $codename".Trim()
$body = getReleaseBody $notes.Body $previous
Write-Host "`nCommit: $($notes.Subject)`n$($notes.Body)`n`nRelease: $title`n$body`n`nFiles:`n$($assets -join "`n")`n"

$published = $item -and -not $item.draft
$ready = $published -or ($resuming -and (testDownloads))
$needsChecks = -not $resuming -or $amend
if (-not $ready) { assertBuildTools -Packaging }
if ($DryRun) {
    if ($needsChecks) { Write-Host 'Would run the checks' }
    if ($needsCommit) { Write-Host "Would update the README buttons and $($amend ? 'amend the release commit' : 'commit everything')" }
    if (-not $published) { Write-Host ($ready ? 'Would reuse the finished build' : 'Would build the downloads') }
    if ($needsCommit -or $remote -cne $head) { Write-Host "Would push to origin/$branch" }
    Write-Host ($published ? 'Would verify the published release' : "Would tag $tag, then upload, verify and publish a draft")
    return
}

if (-not $published) {
    if ($needsChecks) {
        $before = getSourceTree
        & "$PSScriptRoot/check.ps1" all
        $checked = getSourceTree
        $edited = @(invokeGit diff-tree -r --name-only $before $checked)
        if ($edited) { throw "Files changed during the checks. Run this again. $($edited -join ', ')" }
        if (!$linked) { updateReadme; $checked = getSourceTree }
        if ((invokeGit rev-parse HEAD) -cne $head -or (getPushBranch) -cne $branch -or (getRemoteHead $branch) -cne $remote) {
            throw 'The branch changed during the checks. Run this again.'
        }
    }
    if ($needsCommit) {
        saveCommit $notes -Amend:$amend
        if ((invokeGit rev-parse 'HEAD^{tree}') -cne $checked) { throw 'The commit is not what was checked. Look at it before continuing.' }
    }
    if (-not $resuming -or $amend) {
        $state = @{ repository = $ghRepo; projectType = $projectType; version = $versionContents; codename = $codename; branch = $branch; previousTag = $previous
            commit = invokeGit rev-parse HEAD; canAmend = $needsCommit; artifacts = @{}; draftId = $null }
        saveState
    }
    if ($needsCommit -and (Test-Path -LiteralPath $commitFile)) { Remove-Item -LiteralPath $commitFile }
    if (-not $ready) { buildRelease }
    assertSource
    if (!(testDownloads)) { throw 'Packages changed during the build. Resume to rebuild the affected targets.' }
    if ((getReleaseBody $notes.Body $previous) -cne $body) { throw 'release.md changed during the build.' }
    $state.canAmend = $false
    saveState
    if ($remote -cne $state.commit) { pushBranch $branch }
    assertPushed $branch
    if (-not $tagged) { invokeGit push origin "$($state.commit):refs/tags/$tag" }
    if ((getRemoteTag $tag) -cne $state.commit) { throw "Could not verify the tag $tag." }
    publishDraft
}
assertPublished
Remove-Item -LiteralPath $releaseFile, $stateFile
if (-not $Agent) { openUrl "$appURL/releases/tag/$tag" }
closeOut
