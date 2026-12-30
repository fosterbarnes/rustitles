# The same in every project. Loaded by pushRelease.ps1, which sets $state, $title, $body, $notes, $previous and $branch.
$releases = "repos/$ghRepo/releases"
$assets = @($downloads.File)

# Only these leaf names can be removed, built or uploaded.
function assertReleaseTargets {
    assertDownloads
    foreach ($script in 'pack.ps1','check.ps1') {
        if (!(Test-Path -LiteralPath "$scriptsDir/$script" -PathType Leaf)) { throw "Missing scripts/$script." }
    }
}

function getReleasePlan {
    if ((github user).login -cne $appPublisher) { throw "Sign in to GitHub CLI as $appPublisher." }
    $all = @(getReleases)
    $previous = getPreviousTag $all
    [pscustomobject]@{
        Repository = $ghRepo
        FirstPublicRelease = !@($all | Where-Object { !$_.draft }).Count
        PreviousTag = $previous
        Targets = $configuredTargets
        Version = $versionContents
    }
}

function github {
    param([Parameter(Mandatory)][string]$Path, [string]$Method = 'GET', [hashtable]$Fields, [string]$File)
    $options = @('api', $Path, '--method', $Method)
    if ($File) { $options += '--input', $File, '-H', 'Content-Type: application/octet-stream' }
    if ($Fields) {
        $OutputEncoding = [Text.UTF8Encoding]::new($false)
        $json = $Fields | ConvertTo-Json -Compress | gh @options --input -
    } else {
        $json = gh @options
    }
    if ($LASTEXITCODE) { throw "GitHub $Method $Path failed." }
    if ($json) { ($json -join "`n") | ConvertFrom-Json }
}

function getReleases {
    $lines = gh api $releases --paginate --jq '.[] | @json'
    if ($LASTEXITCODE) { throw 'Could not list the GitHub releases.' }
    $lines | ForEach-Object { $_ | ConvertFrom-Json }
}

function getPreviousTag {
    param($All)
    if ($All | Where-Object { -not $_.draft -and -not $_.prerelease }) { (github "$releases/latest").tag_name }
}

function getRemoteTag {
    param([Parameter(Mandatory)][string]$Name)
    # An annotated tag has a second line, ending in ^{}, with the commit it points to.
    $refs = @(invokeGit ls-remote origin "refs/tags/$Name" "refs/tags/$Name^{}")
    if ($refs) { ($refs[-1] -split '\s')[0] }
}

function getReleaseBody {
    param([string]$CommitBody, [string]$Previous)
    $text = (Test-Path -LiteralPath $releaseFile) ? [IO.File]::ReadAllText($releaseFile).Replace("`r", '').Trim() : ''
    if (-not $text) { throw 'Missing or empty release.md. Write the release notes first.' }
    if (($text -replace '\s+', ' ') -eq ($CommitBody.Trim() -replace '\s+', ' ')) {
        throw 'release.md repeats the commit message. Write separate notes for the people using the app.'
    }
    if ($Previous) { $text += "`n`n**Full changelog:** [$Previous...$tag]($appURL/compare/$Previous...$tag)" }
    $text
}

function saveState {
    writeFileNoBom -LiteralPath "$stateFile.tmp" -Content ($state | ConvertTo-Json -Depth 5)
    [IO.File]::Move("$stateFile.tmp", $stateFile, $true)
}

# What gets published has to be exactly what was committed.
function assertSource {
    if ((invokeGit rev-parse HEAD) -cne $state.commit -or (getPushBranch) -cne $branch) { throw 'The branch changed during the release.' }
    $changes = @(invokeGit --no-optional-locks status --short --untracked-files=all)
    if ($changes) { throw "Files changed during the release: $($changes -join ', ')" }
}

function getHashes {
    param([string[]]$Names = $assets)
    $hashes = @{}
    foreach ($name in $Names) {
        $file = "$publishFolder/$name"
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            $hashes[$name] = "sha256:$((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant())"
        }
    }
    $hashes
}

function testDownloads {
    param([string[]]$Names = $assets)
    $hashes = getHashes $Names
    foreach ($name in $Names) {
        if (!$hashes[$name] -or $hashes[$name] -cne $state.artifacts[$name]) { return $false }
    }
    $true
}

# Checkpoint complete targets only. An interrupted build never supplies half a target.
function buildRelease {
    foreach ($id in $configuredTargets) {
        $names = @($downloads | Where-Object Target -eq $id | ForEach-Object File)
        if (testDownloads $names) { continue }
        assertSource
        foreach ($name in $names) {
            $state.artifacts.Remove($name)
        }
        saveState
        & "$scriptsDir/pack.ps1" $id | Out-Host
        assertSource
        $hashes = getHashes $names
        $missing = $names | Where-Object { !$hashes[$_] }
        if ($missing) { throw "Missing downloads for $id. $($missing -join ', ')" }
        foreach ($name in $names) { $state.artifacts[$name] = $hashes[$name] }
        saveState
    }
}

function assertOwned {
    param($Item)
    if (-not $state.draftId -or $Item.id -ne $state.draftId -or $Item.tag_name -cne $tag) {
        throw "GitHub has a release or draft for $tag that this script did not make. Look at it before continuing."
    }
}

function assertRelease {
    param($Item)
    assertOwned $Item
    if ($Item.name -cne $title -or "$($Item.body)".Replace("`r", '').Trim() -cne $body -or $Item.prerelease) {
        throw 'The title or notes on GitHub are different.'
    }
    if (@($Item.assets).Count -ne $assets.Count) { throw 'GitHub has a different set of files.' }
    foreach ($name in $assets) {
        $asset = $Item.assets | Where-Object name -CEQ $name
        if ($asset.state -cne 'uploaded' -or $asset.digest -cne $state.artifacts[$name]) { throw "The file on GitHub is different: $name" }
    }
}

function getDraft {
    $item = github "$releases/$($state.draftId)"
    assertOwned $item
    if (-not $item.draft) { throw 'The release is already public, so it will not be edited.' }
    $item
}

function publishDraft {
    $fields = @{ name = $title; body = $body; tag_name = $tag; draft = $true; prerelease = $false }
    if ($state.draftId) {
        getDraft | Out-Null
        github "$releases/$($state.draftId)" PATCH $fields | Out-Null
    } else {
        $state.draftId = (github $releases POST $fields).id
        if (-not $state.draftId) { throw 'GitHub did not return the new draft.' }
        saveState
    }
    $path = "$releases/$($state.draftId)"
    foreach ($asset in (getDraft).assets) {
        if ($asset.state -cne 'uploaded' -or $asset.digest -cne $state.artifacts[$asset.name]) {
            github "$releases/assets/$($asset.id)" DELETE | Out-Null
        }
    }
    $present = @((getDraft).assets.name)
    foreach ($name in $assets) {
        if ($name -cin $present) { continue }
        Write-Host "Uploading $name"
        github "https://uploads.github.com/$path/assets?name=$name" POST -File "$publishFolder/$name" | Out-Null
    }
    assertRelease (getDraft)
    assertSource
    assertPushed $branch
    if ((getRemoteTag $tag) -cne $state.commit) { throw "The tag $tag moved." }
    if ((getReleaseBody $notes.Body $previous) -cne $body) { throw 'release.md changed during the upload. Run this again.' }
    github $path PATCH @{ draft = $false } | Out-Null
}

function assertPublished {
    $item = github "$releases/$($state.draftId)"
    if ($item.draft) { throw 'The release is still a draft.' }
    assertSource
    assertPushed $branch
    if ((getRemoteTag $tag) -cne $state.commit) { throw "The tag $tag is not on the released commit." }
    assertRelease $item
    Write-Host "Published and verified $($item.html_url) with $($assets.Count) files."
}
