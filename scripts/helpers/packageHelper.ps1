# Makes icon.ico, the smaller PNGs and the installer images from icon.png. Needs ImageMagick.
function makeIcons {
    $icon = "$iconFolder/icon.png"
    foreach ($size in 512, 256, 128, 64, 32) {
        runNativeCommand magick @($icon, '-resize', "${size}x$size", "$iconFolder/icon$size.png") "$size px icon"
    }
    runNativeCommand magick @($icon, '-define', 'icon:auto-resize=256,128,64,48,32,16', "$iconFolder/icon.ico") 'icon.ico'
    runNativeCommand magick @($icon, '-resize', '256x256', "$iconFolder/installer-wizard-small.png") 'Small installer image'
    runNativeCommand magick @($icon, '-background', 'black', '-gravity', 'center', '-resize', '240x459', '-extent', '240x459',
        "$iconFolder/installer-wizard-large.png") 'Large installer image'
}

# Compilers like to leave the path of the source in the app, and with it the name of the Windows account.
function assertNoHomePath {
    param([Parameter(Mandatory)][string]$Folder)
    foreach ($file in Get-ChildItem -LiteralPath $Folder -Recurse -File -Include '*.exe', '*.dll', '*.com') {
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        foreach ($encoding in [Text.Encoding]::Latin1, [Text.Encoding]::Unicode) {
            foreach ($path in $HOME, $HOME.Replace('\', '/')) {
                if ($encoding.GetString($bytes).Contains($path, 'OrdinalIgnoreCase')) { throw "$($file.Name) contains the path of your home folder." }
            }
        }
    }
}

# Only replace complete target sets. Keep a rollback copy until every move succeeds.
function installPackagesFromStage($Stage, $Assets) {
    foreach ($asset in $Assets) {
        $source = Get-Item -LiteralPath "$Stage/$($asset.File)" -ErrorAction Stop
        if ($source.PSIsContainer -or !$source.Length) { throw "Invalid package $($asset.File)." }
    }
    $id = $Assets[0].Target
    $suffix = switch ($id.Split('-')[0]) {
        Windows { '(_installer\.exe|_portable\.(zip|exe))' }
        macOS   { '(\.app\.zip|\.dmg)' }
        Linux   { '\.tar\.gz' }
    }
    $pattern = '^' + [regex]::Escape($projectName) + "_v$($versionPattern)_" + [regex]::Escape($id) + $suffix + '$'
    $old = @(Get-ChildItem -LiteralPath $publishFolder -File | Where-Object { $_.Name -match $pattern -or $_.Name -in $Assets.File })
    $backup = New-Item -ItemType Directory -Path "$Stage/previous"
    $added = @()
    try {
        foreach ($file in $old) { [IO.File]::Move($file.FullName, "$backup/$($file.Name)") }
        foreach ($asset in $Assets) {
            $file = $asset.File
            [IO.File]::Move("$Stage/$file", "$publishFolder/$file")
            $added += $file
        }
    } catch {
        foreach ($file in $added) { [IO.File]::Move("$publishFolder/$file", "$Stage/$file") }
        foreach ($file in Get-ChildItem -LiteralPath $backup -File) {
            [IO.File]::Move($file.FullName, "$publishFolder/$($file.Name)")
        }
        throw
    }
    foreach ($file in $added) { Write-Host "Made publish/$file" }
}
