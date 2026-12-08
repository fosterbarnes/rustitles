#requires -Version 7.0
# Non-interactive push for the agent-push skill. agentPush.json beside this script says which steps
# this repo has; -Context prints them (and only them) plus what the agent needs to write
# buildNotes.txt. The default mode validates it, folds checkpoint commits, runs prePush.ps1 and
# push.ps1 quietly, then reports. Releases stay with multiBuild.ps1 and pushRelease.ps1 (user-run).
# -Tags prints 10 candidate version tags; -SetTag writes the one the user picked.
# -DryRun runs every check and the real prePush.ps1, then push.ps1 -DryRun; nothing is committed.
# The user picks the version bump: -Context prints an ACTION line to ask; -Bump applies the answer,
# and -NoBump lets a push with code changes keep the current version.
# -Quick pushes changes that touch no app files (agentPush.json "appPaths"): plain line 1, no build notes, tag, bump or checks.
# CmdletBinding: an unknown flag must fail, not fall into $args and run the default push.
[CmdletBinding()]
param(
    [Alias('h')][switch]$Help,
    [switch]$Context, [switch]$Tags, [string]$SetTag,
    [ValidateSet('major', 'minor', 'patch')][string]$Bump, [switch]$NoBump, [switch]$DryRun, [switch]$Quick
)
$ErrorActionPreference = 'Stop'
if ($Help) {
    Write-Host 'agentPush.ps1 [-Context | -Tags | -SetTag <tag> | -Bump major|minor|patch] [-NoBump] [-DryRun] [-Quick]'
    Write-Host 'No mode flag: validate buildNotes.txt, run prePush.ps1 and push.ps1, then report.'
    return
}
. (Join-Path $PSScriptRoot 'scriptHelper.ps1')
Set-Location -LiteralPath $repoRoot

$settings = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'agentPush.json') -Raw | ConvertFrom-Json
$steps = @(
    if ($settings.buildNotes) { 'buildNotes' }
    if ($settings.tags) { 'tag' }
    'message'
    if ($settings.tests) { 'tests' }
    'push'
)

$current = requireVersion
$headVersion = getHeadVersion
if ($Tags -or $SetTag) {
    if (-not $settings.tags) { throw 'Version tags are off for this repo (agentPush.json "tags").' }
    if ($Tags) { getVersionTags 10; return }
    $set = setVersionTag $SetTag
    Write-Host "line 1: v$current $set [<label> > <summary>]"
    return
}
if ($Bump) {
    if ($current -ne $headVersion) { throw "Already bumped since the last commit ($headVersion -> $current)." }
    $next = bumpVersionPart $Bump
    Write-Host "line 1: v$next $(requireVersionTag) [<label> > <summary>]"
    return
}
$tagWord = requireVersionTag
$notesChanged = testBuildNotesChanged

$unbumped = getUnbumpedCodeChanges
$bumpFix = "Code changed but the version is still $current and no bump was chosen. Ask the user, then run " +
    'agentPush.ps1 -Bump patch|minor|major (and update the buildNotes.md heading and Version bullet), ' +
    'or push with agentPush.ps1 -NoBump.'

# Commits since the last push. All `checkpoint:` commits (core "Local commits") are folded back into
# uncommitted changes before the push; any other commit stops the push for the user to decide.
$unpushed = @(git log '@{u}..HEAD' --format=%s)
if ($LASTEXITCODE) { throw 'git log @{u}..HEAD failed: the branch needs an upstream.' }
$strangers = @($unpushed | Where-Object { $_ -notlike 'checkpoint:*' })

# Folds checkpoint commits (not under -DryRun), runs each script in-process (closeOut is a no-op when
# not the -File entry; log tail printed only on failure), then reports the pushed commit.
function invokePushScripts {
    param([Parameter(Mandatory)][string[]]$Scripts)
    if ($unpushed -and -not $DryRun) {
        runNativeCommand git @('reset', '--soft', '@{u}') 'git reset --soft @{u} (fold checkpoints)'
        if (git log '@{u}..HEAD' --format=%s) { throw 'Checkpoint fold left commits ahead of the upstream.' }
        Write-Host "Folded $($unpushed.Count) checkpoint commit(s); their changes are staged."
    }
    foreach ($step in $Scripts) {
        $stepArgs = @{}
        if ($DryRun -and $step -eq 'push') { $stepArgs.DryRun = $true }
        $log = [Collections.Generic.List[string]]::new()
        try { & (Join-Path $PSScriptRoot "$step.ps1") @stepArgs *>&1 | ForEach-Object { $log.Add("$_") } }
        catch {
            $log | Select-Object -Last 40
            throw "$step.ps1 failed: $_"
        }
        if ($stepArgs.Count) { $log; continue }
        Write-Host "$step.ps1 passed."
        # multiBuild skips unreachable hosts without failing; keep that visible.
        $log | Where-Object { $_ -match '^(Skipping \w+:|Not built \()' }
    }
    if ($DryRun) { return }
    Set-Location -LiteralPath $repoRoot
    Write-Host "--- pushed $(git rev-parse --short=7 HEAD) to origin/$(git branch --show-current)"
    git show -s --format=%B HEAD
    git show --name-status --format= HEAD
}

# Quick push: no path changed since the upstream may match agentPush.json "appPaths"; an app file
# needs the full push (bump choice, build notes, checks).
if ($Quick) {
    if (-not $settings.appPaths) { throw 'agentPush.json has no "appPaths"; quick push needs it.' }
    $blockers = @(@(git -c core.quotepath=false diff --name-only '@{u}') + @(git -c core.quotepath=false ls-files -o --exclude-standard) |
        Where-Object { $_ -and $_ -match $settings.appPaths -and $_ -notmatch '\.md$' })
    if ($Context) {
        Write-Host "branch: $(git branch --show-current)"
        Write-Host 'steps: message, push'
        Write-Host 'line 1: a plain summary, 72 characters or fewer, no version or tag; body optional'
        Write-Host 'message file: buildNotes.txt at the repo root (git-ignored)'
        Write-Host '--- status'
        git status --short 2>$null
        Write-Host '--- last 10 subjects'
        git log -10 --format=%s
        if ($unpushed -and -not $strangers) { Write-Host "NOTE: $($unpushed.Count) checkpoint commit(s) will be folded into this push." }
        if ($strangers) { Write-Host "ACTION: unpushed commits that are not checkpoints; ask the user before pushing: $($strangers -join ' | ')" }
        if ($blockers) { Write-Host "ACTION: not a quick push (app files changed); use the full push. App files: $($blockers -join ', ')" }
        if ($notesChanged) { Write-Host 'WARN: buildNotes.txt already holds a new message; overwrite it.' }
        return
    }
    if ($strangers) { throw "Unpushed commits that are not checkpoints: $($strangers -join ' | '). Ask the user." }
    if ($blockers) { throw "Not a quick push (app files changed); use the full push. App files: $($blockers -join ', ')" }
    if (-not $notesChanged) { throw 'buildNotes.txt is unchanged since the last commit; write the new message first.' }
    $subject = @([IO.File]::ReadAllLines($buildNotes))[0].Trim()
    if ($subject.Length -gt 72) { throw "Line 1 is $($subject.Length) characters; the limit is 72." }
    if ($subject -match '[^\x20-\x7E]') { throw 'Line 1 must be plain ASCII.' }
    invokePushScripts @('push')
    return
}

if ($Context) {
    Write-Host "branch: $(git branch --show-current)  version: $current $tagWord"
    Write-Host "steps: $($steps -join ', ')"
    Write-Host "line 1: v$current $tagWord [<label> > <summary>]"
    Write-Host 'message file: buildNotes.txt at the repo root (git-ignored)'
    if ($settings.subjectRules) {
        Write-Host "labels (decision order; rules in $($settings.subjectRules)): $($commitLabels -join ' ')"
    }
    Write-Host 'release: off (run multiBuild.ps1 and pushRelease.ps1 yourself)'
    Write-Host '--- status'
    git status --short 2>$null
    if ($settings.buildNotes) {
        # buildNotes.md is gitignored here, so show its newest entry instead of a diff.
        Write-Host '--- newest buildNotes.md entry'
        $notesMd = Join-Path $repoRoot $settings.buildNotes
        if (Test-Path -LiteralPath $notesMd) {
            $entry = [regex]::Match([IO.File]::ReadAllText($notesMd), '(?ms)^## \d{4}-.*?(?=^---\s*$|\z)')
            if ($entry.Success) { $entry.Value.TrimEnd() }
        }
    }
    Write-Host '--- last 10 subjects'
    git log -10 --format=%s
    Write-Host '--- last commit message (style sample)'
    git log -1 --format=%B
    if ($unpushed -and -not $strangers) { Write-Host "NOTE: $($unpushed.Count) checkpoint commit(s) will be folded into this push." }
    if ($strangers) { Write-Host "ACTION: unpushed commits that are not checkpoints; ask the user before pushing: $($strangers -join ' | ')" }
    if ($notesChanged) { Write-Host 'WARN: buildNotes.txt already holds a new message; overwrite it.' }
    if ($current -ne $headVersion) {
        Write-Host "version: bumped since the last commit ($headVersion -> $current)"
        return
    }
    # Patch is the usual answer for code changes; docs and notes alone usually keep the version.
    $choices = @(
        "patch ($(getNextVersion patch))", "minor ($(getNextVersion minor))", "major ($(getNextVersion major))"
    )
    $choices = if ($unbumped) { $choices + "none (keep $current)" } else { @("none (keep $current)") + $choices }
    Write-Host ("ACTION: ask the user whether to bump the version for this push. Options, recommended first: $($choices -join ', '). " +
        'Apply major/minor/patch with agentPush.ps1 -Bump <part> before writing buildNotes.txt; for none, ' +
        "push with agentPush.ps1 -NoBump$(if (-not $unbumped) { ' (no code changed, so -NoBump is optional)' }).")
    return
}

# Fail on a bad message or state before the slow checks run; -DryRun collects every problem and keeps going.
$problems = [Collections.Generic.List[string]]::new()
function check([scriptblock]$Test) {
    try { & $Test } catch { if (-not $DryRun) { throw }; $problems.Add("$_") }
}
check { if ($strangers) { throw "Unpushed commits that are not checkpoints: $($strangers -join ' | '). Ask the user." } }
check { if ($unbumped -and -not $NoBump) { throw "$bumpFix Changed: $($unbumped -join ', ')" } }
check { if (-not $notesChanged) { throw 'buildNotes.txt is unchanged since the last commit; write the new message first.' } }
check {
    $lines = @([IO.File]::ReadAllLines($buildNotes))
    assertCommitSubject $lines[0].Trim() "v$current $tagWord"
    if ($lines.Count -lt 3 -or $lines[1].Trim() -or -not ($lines[2..($lines.Count - 1)] -join '').Trim()) {
        throw 'buildNotes.txt needs line 1, one blank line, then a non-empty body.'
    }
}

invokePushScripts @('prePush', 'push')

if ($DryRun) {
    Write-Host '--- dry run: nothing was committed or pushed'
    if ($problems) { throw "agentPush would stop before prePush:`n- $($problems -join "`n- ")" }
    Write-Host 'agentPush would pass.'
}
