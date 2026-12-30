#requires -Version 7.0
# The same in every project. Tests pushing and releasing in a throwaway repo with real Git, a fake GitHub and fake builds.
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'testScripts.ps1: tests the push and release scripts. Nothing leaves this PC, and the app is not built.'; return }
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "scripts-$([guid]::NewGuid())"
$saved = @{}
foreach ($name in 'PATH', 'GIT_ALLOW_PROTOCOL') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$mock = @{ item = $null; latest = $null; builds = 0; tests = 0; writes = 0; opened = 0; nextId = 10; login = 'fosterbarnes' }

function expect {
    param($Condition, [string]$Message)
    if (-not $Condition) { throw "Test failed: $Message" }
}
function rejects {
    param([scriptblock]$Action, [string]$Pattern)
    try { & $Action | Out-Null } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw "Expected an error matching '$Pattern'"
}
function localGit {
    git @args
    if ($LASTEXITCODE) { throw "git $args failed" }
}
function getHead { localGit rev-parse HEAD }
function getPushed { (localGit ls-remote origin refs/heads/main).Split("`t")[0] }
function getVersion { (Get-Content VERSION -Raw).Trim() }

# Answers like the GitHub CLI and keeps the release in memory.
function gh {
    if ($mock.denyGitHub) { throw 'Versioned pushes must not query GitHub releases.' }
    $global:LASTEXITCODE = 0
    $path = $args[1]
    $entry = $mock.item
    if ($args -contains '--paginate') {
        foreach ($one in $mock.latest, $entry) { if ($one) { $one | ConvertTo-Json -Depth 5 -Compress } }
        return
    }
    if ($path -eq 'user') { return @{ login = $mock.login } | ConvertTo-Json }
    $method = $args[3]
    if ($method -eq 'GET') { return ($path.EndsWith('/latest') ? $mock.latest : $entry) | ConvertTo-Json -Depth 5 }
    $mock.writes++
    if ($path.StartsWith('https://uploads.github.com/')) {
        $name = $path.Split('=')[-1]
        if ($mock.failUpload -and $name -like '*arm64*') { throw 'Upload interrupted' }
        $hash = (Get-FileHash -LiteralPath $args[5]).Hash.ToLowerInvariant()
        $entry.assets += @{ name = $name; id = $mock.nextId++; state = 'uploaded'; digest = "sha256:$hash" }
    } elseif ($method -eq 'DELETE') {
        $entry.assets = @($entry.assets | Where-Object id -NE $path.Split('/')[-1])
        return
    } else {
        $data = ($input -join '') | ConvertFrom-Json -AsHashtable
        if ($method -eq 'POST') {
            expect ($data.draft -and -not $entry) 'a release must start as a draft'
            $mock.item = $entry = @{ id = 5; assets = @(); html_url = 'https://example.test' }
        }
        foreach ($key in $data.Keys) { $entry[$key] = $data[$key] }
        if (-not $entry.draft) {
            expect ($entry.assets.Count -eq 4) 'published before every upload'
            if ($mock.disconnect) { throw 'Disconnected after publication' }
        }
    }
    $entry | ConvertTo-Json -Depth 5
}

# Counts the pages the scripts would open in the browser.
function Start-Process { $mock.opened++ }

Push-Location
try {
    if ($env:GIT_DIR -or $env:GIT_WORK_TREE -or $env:GIT_INDEX_FILE) { throw 'Run outside a Git hook.' }
    $env:GIT_ALLOW_PROTOCOL = 'file'
    $repo = Join-Path $root 'test checkout'
    New-Item -ItemType Directory -Path "$repo/scripts" -Force | Out-Null
    Set-Location $repo
    # Never import local overrides, credentials or remote builders into the test repo.
    $inputs = 'agentPush','push','bump','pushRelease','helpers/scriptHelper','helpers/releaseHelper'
    New-Item -ItemType Directory scripts/helpers | Out-Null
    foreach ($name in $inputs) {
        Copy-Item -LiteralPath "$PSScriptRoot/$name.ps1" -Destination "scripts/$name.ps1"
    }
    expect (@(Get-ChildItem scripts -Recurse -File).Count -eq $inputs.Count) 'only required scripts enter the fixture'
    Set-Content .gitignore '/publish/', '/commit.md', '/release.md', '/scripts/releaseState.json', '/scripts/releaseState.json.tmp', '/scripts/remoteHelper.ps1'
    Set-Content README.md '# sample', '<!-- Quick Reference -->', '<!-- End Quick Reference -->', 'The end'
    Set-Content VERSION 0.1.0
    Set-Content app.json '{ "version": "0.1.0" }'
    Set-Content scripts/config.ps1 @'
$projectType = 'Published'
$targets = @{ Windows = 'x64', 'arm64' }
$projectName = 'sample'
$repoName = 'sample-repo'
$appPublisher = 'fosterbarnes'
if ($mock.incomplete) { $downloads = @(@{ Target = 'Windows-x64'; File = 'example.zip' }) }
$packages = @{ Windows = 'installer','zip' }
$versionFiles = @{ 'app.json' = '(?<="version": ")[^"]+' }

'@
    Set-Content scripts/helpers/buildHelper.ps1 "function assertBuildTools { if (`$mock.offline) { throw 'Unavailable target' } }"
    Set-Content scripts/check.ps1 @'
param([string]$Target, [switch]$RefreshReadme)
. "$PSScriptRoot/helpers/scriptHelper.ps1"
$mock.tests++
if ($mock.failTests) { throw 'Checks failed' }
if ($mock.editDuringTests) { Set-Content change.txt 'edited during the checks' }
checkDownloadLinks -Refresh:$RefreshReadme
'@
    # The files hold the commit they were built from.
    Set-Content scripts/pack.ps1 @'
param([string]$Target)
. "$PSScriptRoot/helpers/scriptHelper.ps1"
$mock.builds++
$arch = $Target.Split('-')[1]
$mock.lastBuilt = $arch
if ($mock.failTarget -eq $arch) { throw "Offline $arch" }
if ($mock.failBuild) { throw 'Build failed' }
if ($mock.editDuringBuild) { Set-Content change.txt 'edited during the build' }
New-Item -ItemType Directory $publishFolder -Force | Out-Null
foreach ($download in $downloads | Where-Object Target -eq $Target) { Set-Content "$publishFolder/$($download.File)" "$($download.Label) $(git rev-parse HEAD)" }
'@
    New-Item -ItemType File -Path "$root/ISCC.exe" | Out-Null
    $env:PATH = "$root;$env:PATH"
    localGit init -q -b main
    localGit config core.hooksPath "$root/no-hooks"
    localGit config commit.gpgSign false
    localGit config core.autocrlf false
    localGit config user.name test
    localGit config user.email test@example.test
    localGit init -q --bare "$root/origin.git"
    $url = 'https://github.com/fosterbarnes/sample-repo'
    localGit remote add origin $url
    localGit config "url.$root/origin.git.insteadOf" $url
    $agent = './scripts/agentPush.ps1'
    $state = 'scripts/releaseState.json'

    Write-Host '--- a new project'
    Set-Content commit.md '[feat. > start the project]'
    & $agent -DryRun
    expect (-not (git rev-parse -q --verify HEAD)) 'a dry run commits nothing'
    Set-Content release.md '- First version.'
    rejects { & $agent -Release } 'Push without a release first'
    & $agent
    expect ((getHead) -eq (getPushed)) 'the first push creates the branch'
    $plan = & ./scripts/pushRelease.ps1 -Plan
    expect ($plan.FirstPublicRelease -and !$plan.PreviousTag -and $plan.Targets.Count -eq 2 -and !$mock.writes) 'read-only first release plan'
    $old = getVersion
    Set-Content commit.md "v$old firstBuild [docs > add download buttons]"
    & $agent -Release
    expect ($mock.item.name -ceq "sample v$old firstBuild" -and $mock.item.body -eq '- First version.') 'the first release keeps the version'
    $mock.latest = $mock.item
    $mock.item = $null
    $mock.builds = $mock.tests = $mock.writes = 0

    Write-Host '--- ordinary pushes'
    $first = getHead
    rejects { & $agent } 'Nothing to commit'
    Set-Content change.txt ordinary
    rejects { & $agent } 'Missing commit.md'
    foreach ($bad in 'bad', '[a > x; b > y; c > z]', "[a > caf$([char]0xe9)]", "[a > $('x' * 95)]", "v$old ggGg [a > b]") {
        Set-Content commit.md $bad
        rejects { & $agent } 'Invalid subject'
    }
    Set-Content commit.md "[a > b]`nno blank line"
    rejects { & $agent } 'blank line'
    Set-Content commit.md '[tests > cover uploads]'
    rejects { & $agent -AmendCommit $first } 'needs -Release'
    localGit add -f commit.md
    rejects { & $agent } 'staged or tracked'
    localGit rm -q --cached commit.md
    $rules = Get-Content .gitignore
    Set-Content .gitignore ($rules -ne '/scripts/remoteHelper.ps1')
    rejects { & $agent } 'Missing ignore rule for scripts/remoteHelper.ps1'
    Set-Content .gitignore $rules
    Set-Content scripts/remoteHelper.ps1 'private'
    localGit add -f scripts/remoteHelper.ps1
    rejects { & $agent } 'staged or tracked'
    localGit rm -q -f scripts/remoteHelper.ps1
    & $agent -DryRun
    expect ((getHead) -eq $first -and (Test-Path commit.md)) 'a dry run changes nothing'
    & $agent
    expect (-not (Test-Path commit.md) -and -not $mock.builds -and -not $mock.tests) 'an ordinary push only pushes'
    expect ((getHead) -ne $first -and (getHead) -eq (getPushed) -and -not (localGit log -1 --format=%b)) 'ordinary push'
    Set-Content change.txt manual
    & ./scripts/push.ps1 'any message works'
    expect ((localGit log -1 --format=%s) -eq 'any message works' -and (getHead) -eq (getPushed) -and $mock.opened -eq 1) 'manual push'
    Set-Content change.txt again
    Set-Content commit.md "manual title`n`nBody"
    & ./scripts/push.ps1
    expect ((localGit log -1 --format=%b) -match 'Body' -and -not (Test-Path commit.md)) 'manual push with commit.md'
    rejects { & ./scripts/push.ps1 -Force } 'Force'
    Rename-Item scripts/pushRelease.ps1 pushRelease.off
    rejects { & $agent -Release } 'Missing scripts/pushRelease'
    Rename-Item scripts/pushRelease.off pushRelease.ps1

    Write-Host '--- versions'
    foreach ($names in @('major', '+', '-+'), @('minor', '++', '-++'), @('patch', '+++', '-+++')) {
        $results = foreach ($name in $names) { & ./scripts/bump.ps1 $name; getVersion; localGit restore . }
        expect (@($results | Select-Object -Unique).Count -eq 1 -and $results[0] -ne $old) $names[0]
    }
    & ./scripts/bump.ps1 '--'
    expect ((getVersion) -eq '0.0.0' -and (Get-Content app.json -Raw) -match '"0\.0\.0"') 'minor down, in every version file'
    rejects { & ./scripts/bump.ps1 '---' } "can't go down"
    rejects { & ./scripts/bump.ps1 '++++' } 'Unknown argument'
    localGit restore .
    Set-Content app.json '{}'
    rejects { & ./scripts/bump.ps1 } 'Could not find the version in app.json'
    & {
        . ./scripts/helpers/scriptHelper.ps1
        $original = [IO.File]::ReadAllText($version)
        $number = '(?<=")\d+\.\d+\.\d+'
        $versionFiles = @{ 'twice.txt' = 2, $number }
        Set-Content twice.txt "`"$versionContents`" `"$versionContents`""
        assertVersion
        setVersion 7.8.9 | Out-Null
        expect ((Get-Content twice.txt) -eq '"7.8.9" "7.8.9"') 'a version written twice'
        $versionContents = '7.8.9'
        Set-Content twice.txt '"7.8.9" "1.1.1"'
        rejects { assertVersion } 'twice.txt has version'
        $versionFiles = @{ 'twice.txt' = $number }
        rejects { assertVersion } 'Found 2 places instead of 1'
        $tag = 'v7.8.9'
        rejects { assertSubject 'v7.8.9 [fix > save]' -Release } 'firstSecond'
        $codenames = $false
        assertSubject 'v7.8.9 [fix > save]' -Release
        rejects { assertSubject 'v7.8.9 firstSecond [fix > save]' -Release } 'Invalid subject'
        $versionPattern = '\d+\.\d+\.\d+-\d+\.\d+'
        $versionContents = '2.1.6-2.10'
        $versionFiles = @{}
        assertVersion
        expect ((getVersionOrder '2.1.6-2.10') -gt (getVersionOrder 'v2.1.6-2.9')) 'longer versions in order'
        rejects { setVersion 2.1.7 } 'Invalid version'
        [IO.File]::WriteAllText($version, $original)
    }
    Remove-Item twice.txt
    expect ((getVersion) -eq $old) 'a failed bump changes nothing'
    localGit restore .

    Write-Host '--- release checks'
    & ./scripts/bump.ps1 patch
    $v = getVersion
    $before = getHead
    Set-Content commit.md "v$v ggGg [fix > keep zones; feat. > add bar]`n`nPrivate explanation"
    rejects { & $agent } 'version changed'
    Set-Content app.json '{ "version": "9.9.9" }'
    rejects { & $agent -Release } "app.json has version '9.9.9'"
    Set-Content app.json "{ `"version`": `"$v`" }"
    rejects { & $agent -Release } 'empty release.md'
    Set-Content release.md ''
    rejects { & $agent -Release } 'empty release.md'
    Set-Content release.md 'Private explanation'
    rejects { & $agent -Release } 'repeats the commit'
    Set-Content release.md '- Kept zones in place.'
    rejects { & ./scripts/pushRelease.ps1 } 'Commit and push'
    rejects { & $agent -Release -AmendCommit $before } 'can be amended'
    $mock.login = 'someone-else'
    rejects { & $agent -Release } 'Sign in'
    $mock.login = 'fosterbarnes'
    localGit push -q origin "HEAD:refs/tags/v$v"
    rejects { & $agent -Release } 'already exists on another commit'
    localGit push -q origin ":refs/tags/v$v"
    $mock.item = @{ tag_name = "v$v"; draft = $true; id = 99 }
    rejects { & $agent -Release } 'already has a release'
    $mock.item = $null
    $readmeBefore = (Get-FileHash README.md).Hash
    & $agent -Release -DryRun
    expect (-not $mock.writes -and -not $mock.builds -and -not $mock.tests -and -not (Test-Path $state) -and
        (Get-FileHash README.md).Hash -eq $readmeBefore) 'a release dry run changes nothing'

    Write-Host '--- failed tests and builds'
    $plan = & ./scripts/pushRelease.ps1 -Plan
    expect (!$plan.FirstPublicRelease -and $plan.PreviousTag -ceq "v$old") 'subsequent release plan'
    $mock.incomplete = $true
    rejects { & ./scripts/pushRelease.ps1 -Plan } 'No downloads configured for Windows-arm64'
    $mock.incomplete = $false
    $mock.offline = $true
    rejects { & ./scripts/pushRelease.ps1 -Plan } 'Unavailable target'
    rejects { & $agent -Release } 'Unavailable target'
    expect ((getHead) -eq $before -and !$mock.tests -and !$mock.builds -and !$mock.writes) 'preflight stops before checks or mutation'
    $mock.offline = $false
    $mock.failTests = $true
    rejects { & $agent -Release } 'Checks failed'
    $mock.failTests = $false
    $mock.editDuringTests = $true
    rejects { & $agent -Release } 'changed during the checks.*change.txt'
    $mock.editDuringTests = $false
    expect ((getHead) -eq $before -and (Test-Path commit.md) -and -not (Test-Path $state) -and
        -not (localGit diff --cached --name-only)) 'nothing is committed before the checks pass'
    $mock.failBuild = $true
    rejects { & $agent -Release } 'Build failed'
    $failed = getHead
    expect ((localGit rev-parse HEAD^) -eq $before -and (getPushed) -eq $before -and -not (Test-Path commit.md) -and
        (Test-Path release.md) -and (Test-Path $state)) 'a failed build leaves an unpushed commit'
    expect (localGit show HEAD:README.md | Select-String "download/v$v/") 'the release commit has the README links'
    expect (@(localGit show HEAD:README.md | Select-String -SimpleMatch '<tr><th>Windows x64</th><th>Windows arm64</th></tr>').Count -eq 1) 'one row names the download columns'
    $tests = $mock.tests
    rejects { & $agent -Release } 'Build failed'
    expect ($mock.tests -eq $tests -and (getHead) -eq $failed) 'retrying a build does not repeat the checks'
    rejects { & $agent -Release -AmendCommit $failed } 'there has to be a fix'
    Set-Content change.txt corrected
    rejects { & $agent -Release } 'new changes on top'
    rejects { & $agent -Release -AmendCommit $before } 'can be amended'
    Set-Content commit.md "v$v otherName [fix > keep zones]"
    rejects { & $agent -Release -AmendCommit $failed } 'codename has to stay'
    Remove-Item commit.md
    $mock.failBuild = $false
    $mock.editDuringBuild = $true
    rejects { & $agent -Release -AmendCommit $failed } 'Files changed during the release.*change.txt'
    $mock.editDuringBuild = $false
    $released = getHead
    expect ((localGit rev-parse HEAD^) -eq $before -and $released -ne $failed -and $mock.tests -eq $tests + 1 -and
        (localGit show HEAD:change.txt) -eq 'corrected' -and (localGit log -1 --format=%b) -match 'Private') 'amended with the same message'
    expect ((getPushed) -eq $before -and -not $mock.writes) 'files edited during a build are never published'
    localGit restore change.txt

    Write-Host '--- interrupted release'
    Set-Content publish/unrelated.txt 'keep'
    $mock.failTarget = 'arm64'
    rejects { & $agent -Release } 'Offline arm64'
    $savedBuild = Get-Content $state -Raw | ConvertFrom-Json -AsHashtable
    expect ($savedBuild.artifacts.Count -eq 2 -and (getPushed) -eq $before -and !$mock.writes) 'checkpoint one target without publishing'
    expect ((Get-Content publish/unrelated.txt) -eq 'keep') 'preserve unrelated outputs'
    $mock.failTarget = $null
    $resume = [IO.File]::ReadAllText((Resolve-Path $state))
    Set-Content $state ($resume.Replace('sample-repo','different-repo'))
    rejects { & $agent -Release } 'another repository'
    Set-Content $state $resume
    $completed = $mock.builds
    localGit config "url.$root/missing.git.pushInsteadOf" $url
    rejects { & $agent -Release } 'push'
    expect ($mock.builds -eq $completed + 1 -and $mock.lastBuilt -eq 'arm64') 'only the unfinished target rebuilt'
    localGit config --unset "url.$root/missing.git.pushInsteadOf"
    expect ((getPushed) -eq $before -and (getHead) -eq $released -and -not $mock.writes) 'a failed push keeps the commit and build'
    rejects { & ./scripts/bump.ps1 } 'Finish the pending release'
    rejects { & ./scripts/push.ps1 } 'Finish the pending release'
    rejects { & $agent } 'Resume the pending release'
    Set-Content change.txt late
    rejects { & $agent -Release -AmendCommit $released } 'can be amended'
    localGit restore change.txt
    $builds = $mock.builds
    $mock.failUpload = $true
    rejects { & $agent -Release } 'Upload interrupted'
    expect ($mock.item.draft -and $mock.builds -eq $builds -and (getPushed) -eq $released) 'resuming reuses the build'
    expect ($mock.item.body.Contains("/compare/v$old...v$v") -and -not $mock.item.body.Contains('Private') -and
        $mock.item.name -ceq "sample v$v ggGg") 'separate notes with a changelog link'
    Set-Content "publish/sample_v${v}_windows-x64_installer.exe" tampered
    rejects { & $agent -Release } 'Upload interrupted'
    expect ($mock.builds -eq $builds + 1 -and $mock.lastBuilt -eq 'x64' -and (getHead) -eq $released) 'changed downloads are rebuilt'
    $mock.failUpload = $false
    $mock.item.id = 99
    rejects { & $agent -Release } 'did not make'
    $mock.item.id = 5
    $mock.item.body = 'needs repair'
    $mock.item.assets[0].digest = 'sha256:wrong'
    $mock.disconnect = $true
    rejects { & $agent -Release } 'Disconnected'
    expect (-not $mock.item.draft -and (Test-Path $state)) 'published, but the reply was lost'
    $writes = $mock.writes
    $mock.item.name = 'changed on GitHub'
    rejects { & $agent -Release } 'title or notes'
    $mock.item.name = "sample v$v ggGg"
    & $agent -Release
    expect ($mock.writes -eq $writes -and -not (Test-Path $state) -and -not (Test-Path release.md)) 'a public release is only verified'
    foreach ($asset in $mock.item.assets) {
        expect ($asset.digest -eq "sha256:$((Get-FileHash "publish/$($asset.name)").Hash)") "the right $($asset.name) was published"
        expect ((Get-Content "publish/$($asset.name)") -match $released) 'built from the released commit'
    }
    expect (-not (localGit status --porcelain) -and (localGit ls-remote origin "refs/tags/v$v") -match $released) 'tag and clean checkout'

    Write-Host '--- uninterrupted release'
    $mock.disconnect = $false
    $mock.latest = $mock.item
    $mock.item = $null
    $builds = $mock.builds
    & ./scripts/bump.ps1 minor
    Set-Content commit.md "v$(getVersion) nextBuild [feat. > show previews]"
    Set-Content release.md '- Added previews.'
    & $agent -Release
    expect ($mock.builds -eq $builds + 2 -and -not $mock.item.draft -and -not (Test-Path $state) -and
        -not (Test-Path commit.md) -and -not (Test-Path release.md)) 'one build, and all drafts removed'

    Write-Host '--- lower versions'
    $mock.latest = $mock.item
    $mock.item = $null
    & ./scripts/bump.ps1 '--'
    & ./scripts/bump.ps1
    & ./scripts/bump.ps1
    Set-Content commit.md "v$(getVersion) goingBack [fix > go back]"
    Set-Content release.md '- Went back.'
    rejects { & $agent -Release } 'newer than'
    Remove-Item commit.md, release.md
    localGit restore .

    Write-Host '--- manual release'
    $mock.latest = $mock.item = $null
    & ./scripts/bump.ps1 major
    & ./scripts/push.ps1 'only the version'
    Set-Content release.md '- First features.'
    rejects { & ./scripts/pushRelease.ps1 } 'README buttons are for another version'
    $beforeReadme = (Get-FileHash README.md).Hash
    & ./scripts/check.ps1 all
    expect ((Get-FileHash README.md).Hash -eq $beforeReadme) 'checks leave buttons untouched'
    & ./scripts/check.ps1 all -RefreshReadme
    & ./scripts/push.ps1 'manual release'
    $builds = $mock.builds
    & ./scripts/pushRelease.ps1
    expect ($mock.item.body -eq '- First features.' -and $mock.builds -eq $builds + 2 -and
        $mock.item.name -ceq "sample v$(getVersion)") 'first release without a codename or changelog link'

    Write-Host '--- versioned project with dormant publication scripts'
    $tags = @(localGit tag)
    $writes = $mock.writes
    (Get-Content scripts/config.ps1) -replace 'Published', 'Versioned' | Set-Content scripts/config.ps1
    Set-Content $state '{}'
    rejects { & $agent -Release } 'pending release'
    Remove-Item $state
    rejects { & ./scripts/pushRelease.ps1 } 'Only Published'
    rejects { & $agent -Release } 'Prepare a new VERSION'
    & ./scripts/bump.ps1
    Set-Content commit.md "v$(getVersion) clearMoon [fix > update the sample]"
    rejects { & $agent } 'version changed'
    $mock.failTests = $true
    rejects { & $agent -Release } 'Checks failed'
    $mock.failTests = $false
    $mock.editDuringTests = $true
    Set-Content change.txt 'already dirty'
    rejects { & $agent -Release } 'changed during the checks'
    $mock.editDuringTests = $false
    localGit restore change.txt
    $mock.denyGitHub = $true
    & $agent -Release
    expect ((getHead) -eq (getPushed)) 'versioned commit reached the local remote'
    expect ($writes -eq $mock.writes -and ((localGit tag) -join ',') -ceq ($tags -join ',')) 'no tag or publication'
    # A clean checkout can still have an outgoing versioned commit.
    $remoteBefore = getPushed
    & ./scripts/bump.ps1
    localGit add -u
    localGit commit -qm "v$(getVersion) clearMoon [fix > retry a local version]"
    $mock.failTests = $true
    rejects { & $agent -Release } 'Checks failed'
    expect ((getPushed) -eq $remoteBefore) 'failed checks blocked the outgoing version'
    $mock.failTests = $false
    & $agent -Release
    expect ((getHead) -eq (getPushed)) 'checked outgoing version pushed without another commit'
    Write-Host 'All script tests passed.' -ForegroundColor Green
} finally {
    Pop-Location
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    if (Test-Path -LiteralPath $root) {
        $resolved = (Resolve-Path -LiteralPath $root).ProviderPath
        if ($resolved -ne [IO.Path]::GetFullPath($root) -or (Split-Path $resolved -Leaf) -notmatch '^scripts-[0-9a-f-]{36}$') { throw 'Unexpected test folder' }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
