function expandArchitectures($Architectures) {
    if ('universal' -in $Architectures) { return 'x64','arm64' }
    $Architectures
}

function getRustTarget($Architecture) {
    $cpu = @{ x64='x86_64'; arm64='aarch64'; x86='i686' }[$Architecture]
    $system = @{ Windows='pc-windows-msvc'; macOS='apple-darwin'; Linux='unknown-linux-gnu' }[(getHostPlatform)]
    "$cpu-$system"
}

function getAppPath {
    param([Parameter(Mandatory)][string]$Configuration, [Parameter(Mandatory)][string]$Architecture)
    # Debug builds stay in target/debug, where the app keeps the settings of the copy you test with.
    $folder = $Configuration -eq 'Debug' ? 'debug' : "$(getRustTarget $Architecture)/release"
    "$repoRoot/target/$folder/$($IsWindows ? $exeName : $projectName)"
}

# Builds the app and returns its path.
function buildApp {
    param([Parameter(Mandatory)][string]$Configuration, [Parameter(Mandatory)][string]$Architecture)
    $app = getAppPath $Configuration $Architecture
    $options = @('build', '--locked')
    $before = $env:CARGO_ENCODED_RUSTFLAGS
    if ($Configuration -eq 'Release') {
        $options += '--release', '--target', (getRustTarget $Architecture)
        # Keeps the path of your home folder out of the exe, and builds the Visual C++ runtime in.
        $env:CARGO_ENCODED_RUSTFLAGS = "--remap-path-prefix=$HOME=~"
        if ($IsWindows) { $env:CARGO_ENCODED_RUSTFLAGS += [char]0x1f + '-Ctarget-feature=+crt-static' }
    }
    try { runNativeCommand cargo $options "$Configuration $Architecture build" | Out-Host } finally { $env:CARGO_ENCODED_RUSTFLAGS = $before }
    $app
}

function assertProjectTools {
    param($architectures)
    # The shell scripts get their own tools on a Mac, and a container has them on Linux.
    if (!$IsWindows) { return }
    Get-Command cargo, rustc -ErrorAction Stop | Out-Null
    foreach ($arch in expandArchitectures $architectures) {
        $triple = getRustTarget $arch
        $lib = runNativeCommand rustc @('--print','target-libdir','--target',$triple) "Rust $triple"
        if (!(Test-Path "$lib/libstd-*.rlib")) { throw "Install the Rust target $triple." }
    }
}

function localArchitectures($Selected) {
    foreach ($id in $Selected) {
        if ($id.StartsWith("$(getHostPlatform)-")) { $id.Split('-')[1] }
    }
}

# A private helper may run the same scripts on another OS. It must throw on failure.
function invokeRemoteTargets($Selected, $Action, $Destination) {
    $remote = @($Selected | Where-Object { !$_.StartsWith("$(getHostPlatform)-") })
    if (!$remote.Count) { return }
    $helper = "$scriptsDir/remoteHelper.ps1"
    if (!(Test-Path -LiteralPath $helper -PathType Leaf)) {
        throw "No builder for $($remote -join ' '). Run on the target OS or supply scripts/remoteHelper.ps1."
    }
    $options = @{}
    if ($Destination) { $options.Destination = $Destination }
    & $helper -Action $Action -Targets $remote @options | Out-Host
    if (!$?) { throw "Private builder failed during $Action." }
}

function getInnoSetup {
    $iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue)?.Source ?? "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe"
    if (-not (Test-Path -LiteralPath $iscc)) { throw 'Inno Setup 6 was not found. Get it from https://jrsoftware.org/isdl.php' }
    $iscc
}

function assertBuildTools {
    param([string[]]$Selected = $configuredTargets, [switch]$Packaging)
    invokeRemoteTargets $Selected ($Packaging ? 'planPack' : 'plan')
    $architectures = @(localArchitectures $Selected)
    if (!$architectures.Count) { return }
    if ($IsMacOS) { Get-Command lipo,codesign -ErrorAction Stop | Out-Null }
    if ($Packaging) {
        if ($IsWindows) {
            if ('installer' -in $packages.Windows) { getInnoSetup | Out-Null }
        }
        elseif ($IsMacOS) {
            if ('zip' -in $packages.macOS) { Get-Command ditto -ErrorAction Stop | Out-Null }
            if ('dmg' -in $packages.macOS) { Get-Command hdiutil -ErrorAction Stop | Out-Null }
        }
        else { Get-Command tar -ErrorAction Stop | Out-Null }
    }
    assertProjectTools $architectures
}

# --- Running the app

# Asks an app to close. Without -Force it waits for a window that stays open, because that is usually
# a question about unsaved work. An app without a window is stopped.
function closeApp {
    param([Diagnostics.Process[]]$Process, [switch]$Force)
    if (-not $Process) { return }
    foreach ($one in $Process) { [void]$one.CloseMainWindow() }
    $Process | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue
    $told = $false
    while (-not $Force -and ($Process | Where-Object { $_.Refresh(); -not $_.HasExited -and $_.MainWindowHandle -ne 0 })) {
        if (-not $told) { Write-Host "Waiting for $($Process[0].ProcessName) to close. It may be asking about unsaved work."; $told = $true }
        Start-Sleep -Milliseconds 200
    }
    $Process | Where-Object { -not $_.HasExited } | Stop-Process -Force
    $Process | Wait-Process -Timeout 10
}

# Waits for r or q, or until $Process stops by itself.
function readAction {
    param([Diagnostics.Process]$Process)
    # Without a console there are no keys to read.
    if ([Console]::IsInputRedirected) { if ($Process) { $Process.WaitForExit() }; return }
    # Forget keys that were pressed during the build.
    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    while (-not $Process -or -not $Process.HasExited) {
        if (-not [Console]::KeyAvailable) { Start-Sleep -Milliseconds 50; continue }
        switch ([Console]::ReadKey($true).Key) {
            { $_ -in 'R', 'UpArrow' } { return 'restart' }
            'Q' { return 'quit' }
        }
    }
}

# Builds and runs $App for run.ps1. Any other copy that is open is closed once the build works, and opened again at the end.
function runApp {
    param([Parameter(Mandatory)][string]$App, [Parameter(Mandatory)][scriptblock]$Build, [string[]]$Arguments)
    $App = [IO.Path]::GetFullPath($App)
    $name = [IO.Path]::GetFileNameWithoutExtension($App)
    $reopen = @()
    try {
        do {
            # The build can't replace files that are in use.
            closeApp (Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Path -eq $App) -Force
            try { & $Build | Out-Host } catch {
                if ([Console]::IsInputRedirected) { throw }
                Write-Host "`n$($_.Exception.Message)" -ForegroundColor Red
                Write-Host "r , up arrow = try again`nq = quit"
                $action = readAction
                continue
            }
            $others = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
            if ($others | Where-Object { -not $_.Path }) { throw "$name is running as administrator. Close it and try again." }
            $reopen = @($reopen + $others.Path | Select-Object -Unique)
            closeApp $others

            $options = @{ FilePath = $App; WorkingDirectory = Split-Path $App; PassThru = $true }
            if ($Arguments) { $options.ArgumentList = $Arguments }
            $process = Start-Process @options
            [void]$process.Handle # Keeps the exit code readable.
            Write-Host "`n=== running $projectName $versionContents ===`nr , up arrow = rebuild and restart`nq = quit"
            $action = readAction $process
            if (-not $action -and $process.ExitCode) { throw "$projectName stopped with code $($process.ExitCode)." }
        } while ($action -eq 'restart')
    } finally {
        closeApp (Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Path -eq $App) -Force
        foreach ($path in $reopen) { Start-Process -FilePath $path -WorkingDirectory (Split-Path $path) }
    }
}
