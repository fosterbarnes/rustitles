# Builds for Mac and Linux. On such a system the build runs right there. From any other PC it runs over SSH,
# on the computers in machines.ps1 beside this file, which Git ignores:
#   $machines = @{ mac = 'my-mac'; linux = 'me@my-linux' }

$sshOptions = '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'ServerAliveInterval=30'
$remotePath = 'export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"'

function getMachine($Architecture) {
    if (Test-Path -LiteralPath "$PSScriptRoot/machines.ps1") { . "$PSScriptRoot/machines.ps1" }
    if (!$machines -or !$machines[$Architecture]) { throw "This PC can't build for $Architecture. Put a computer that can in scripts/core/machines.ps1. remoteHelper.ps1 shows how." }
    $machines[$Architecture]
}

# Finds out before a long build whether the other computer is on and has the tools.
function testMachine($Architecture) {
    $tools = $Architecture -eq 'mac' ? 'cargo rustup lipo iconutil codesign' : 'podman'
    $command = "$remotePath; for tool in $tools; do command -v `$tool > /dev/null || echo missing: `$tool; done; echo ready"
    if ($Architecture -eq (getHostArchitecture)) { $machine = 'This computer'; $answer = bash -c $command }
    else { $machine = getMachine $Architecture; $answer = ssh @sshOptions $machine $command 2>$null }
    $answer = @($answer)
    if ($answer -notcontains 'ready') { throw "$machine doesn't answer. It has to be on to build for $Architecture." }
    $missing = @($answer -like 'missing: *' -replace 'missing: ')
    if ($missing) { throw "$machine needs $($missing -join ', ') to build for $Architecture." }
    Write-Host "$machine is ready to build for $Architecture."
}

# The downloads end up in $Folder.
function buildElsewhere($Architecture, $Folder) {
    testMachine $Architecture
    $files = @(getPackage $Architecture)
    $build = "bash scripts/core/$($Architecture -eq 'mac' ? 'buildMac.sh' : 'buildLinux.sh') $projectName $appVersion $files"
    if ($Architecture -eq (getHostArchitecture)) { runNativeCommand bash @('-c', $build) "$Architecture build"; return }

    # Only sends what Git would commit, so nothing private goes along.
    if (!(testRepo)) { throw 'Run git init first. The build only sends the files Git knows about to the other computer.' }
    $machine = getMachine $Architecture
    $source = Join-Path ([IO.Path]::GetTempPath()) "source-$([guid]::NewGuid())"
    try {
        $list = invokeGit -c core.quotepath=false ls-files --cached --others --exclude-standard | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
        writeFile "$source.txt" (($list -join "`n") + "`n")
        # Another tar on the PATH may read C: as the name of a computer.
        $tar = $IsWindows ? "$env:SystemRoot/System32/tar.exe" : 'tar'
        runNativeCommand $tar @('-czf', "$source.tgz", '-T', "$source.txt") 'Packing the source'
        # The compiled parts stay there, so the next build is faster.
        $remote = ".app-builds/$projectName"
        runNativeCommand ssh ($sshOptions + @($machine, "mkdir -p $remote && find $remote -mindepth 1 -maxdepth 1 ! -name target -exec rm -rf {} +")) 'Preparing the build folder'
        runNativeCommand scp ($sshOptions + @('-q', "$source.tgz", "$($machine):$remote/source.tgz")) 'Sending the source'
        runNativeCommand ssh ($sshOptions + @($machine, "$remotePath; cd $remote && tar -xzf source.tgz && $build")) "$Architecture build"
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        foreach ($file in $files) { runNativeCommand scp ($sshOptions + @('-q', "$($machine):$remote/publish/build/$Architecture/$file", "$Folder/")) "Getting $file" }
    } finally { Remove-Item "$source.*" }
}
