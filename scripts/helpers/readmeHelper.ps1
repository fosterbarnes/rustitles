# This README has its own layout, with a heading per system and the commands for the .deb.
function getReadme {
    $assetBase = 'https://raw.githubusercontent.com/fosterbarnes/res/main/btn'
    $assetBaseRefs = 'https://raw.githubusercontent.com/fosterbarnes/res/refs/heads/main/btn'
    function buttonCell([string]$AssetName, [string]$ImageUrl, [string]$Alt) {
        @(
            '      <td align="center" valign="top">'
            "        <a href=`"$appURL/releases/download/$tag/$AssetName`">"
            "          <img src=`"$ImageUrl`" width=`"180`" height=`"auto`" alt=`"$Alt`"/>"
            '        </a>'
            '      </td>'
        )
    }
    $lines = @(
        ''
        '### Windows'
        ''
        '<table border="0">'
        '  <tbody>'
        '    <tr>'
        buttonCell 'rustitles_win_x64_installer.exe' "$assetBase/x64Installer.svg" 'x64 installer'
        buttonCell 'rustitles_win_x64_portable.exe' "$assetBase/x64Portable.svg" 'x64 portable'
        '    </tr>'
        '    <tr>'
        buttonCell 'rustitles_win_ARM64_installer.exe' "$assetBase/arm64.svg" 'ARM64 installer'
        buttonCell 'rustitles_win_ARM64_portable.exe' "$assetBase/arm64Portable.svg" 'ARM64 portable'
        '    </tr>'
        '  </tbody>'
        '</table>'
        ''
        '### macOS'
        ''
        '<table border="0">'
        '  <tbody>'
        '    <tr>'
        buttonCell 'rustitles_app_macOS.zip' "$assetBase/appleArm.svg" 'Universal macOS app'
        buttonCell 'rustitles_app_macOS.zip' "$assetBase/appleIntel.svg" 'Universal macOS app'
        '    </tr>'
        '  </tbody>'
        '</table>'
        ''
        '### Linux'
        ''
        '<table border="0">'
        '  <tbody>'
        '    <tr>'
        buttonCell 'rustitles.deb' "$assetBaseRefs/deb.svg" 'Linux DEB package'
        buttonCell 'rustitles.AppImage' "$assetBaseRefs/appImage.svg" 'Linux AppImage'
        '    </tr>'
        '  </tbody>'
        '</table>'
        ''
        'Or install the `.deb` directly from the terminal:'
        ''
        '```bash'
        'wget https://github.com/fosterbarnes/rustitles/releases/latest/download/rustitles.deb'
        'sudo apt install ./rustitles.deb'
        '```'
        ''
    )
    $parts = [IO.File]::ReadAllText($readme) -split '(<!-- (?:End )?Quick Reference -->)'
    if ($parts.Count -ne 5) { throw 'The README needs one pair of Quick Reference markers.' }
    $newLine = $parts[0].Contains("`r`n") ? "`r`n" : "`n"
    $parts[2] = (@('') + $lines + @('')) -join $newLine
    -join $parts
}
