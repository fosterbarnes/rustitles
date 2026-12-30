$supportedTargets = 'Windows-x64', 'Windows-arm64', 'macOS-universal', 'Linux-x64'
$projectType = 'Published'
$targets = @{ Windows = 'x64', 'arm64'; macOS = 'universal'; Linux = 'x64' }
$packages = @{ Windows = 'installer', 'exe'; macOS = 'zip'; Linux = 'deb', 'appimage' }
$projectName = 'rustitles'
$repoName = 'rustitles'
$appPublisher = 'fosterbarnes'
$exeName = 'rustitles.exe'
# Never change these: updates would install as a second app.
$appId = @{ x64 = '{E4B7C8A1-2D3F-4A90-8B1C-71F0A2D9E401}'; arm64 = '{E4B7C8A1-2D3F-4A90-8B1C-71F0A2D9E402}' }
$versionFiles = @{
    'crate/src/version.txt' = '\d+\.\d+\.\d+'
    'crate/src/config.rs' = '(?<=APP_VERSION: &str = ")[^"]+'
    'crate/Cargo.toml' = '(?<=^\[package\]\r?\nname = "rustitles"\r?\nversion = ")[^"]+'
    'Cargo.lock' = '(?<=\nname = "rustitles"\r?\nversion = ")[^"]+'
}
# The names carry no version, because the README links to latest/download/rustitles.deb.
$downloads = @(
    @{ Target = 'Windows-x64'; Kind = 'installer'; File = 'rustitles_win_x64_installer.exe' }
    @{ Target = 'Windows-x64'; Kind = 'exe'; File = 'rustitles_win_x64_portable.exe' }
    @{ Target = 'Windows-arm64'; Kind = 'installer'; File = 'rustitles_win_ARM64_installer.exe' }
    @{ Target = 'Windows-arm64'; Kind = 'exe'; File = 'rustitles_win_ARM64_portable.exe' }
    @{ Target = 'macOS-universal'; Kind = 'zip'; File = 'rustitles_app_macOS.zip' }
    @{ Target = 'Linux-x64'; Kind = 'deb'; File = 'rustitles.deb' }
    @{ Target = 'Linux-x64'; Kind = 'appimage'; File = 'rustitles.AppImage' }
)
. "$scriptsDir/helpers/readmeHelper.ps1"
