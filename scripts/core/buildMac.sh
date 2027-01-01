#!/usr/bin/env bash
# Makes a zipped app for both kinds of Mac: buildMac.sh <name> <version> <zip file>. Runs on a Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
name=$1 version=$2 zip=$3
out="$PWD/publish/build/mac"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"
app="$work/$name.app"
mkdir -p "$out" "$app/Contents/MacOS" "$app/Contents/Resources"

# Keeps the path of the home folder out of the app.
export RUSTFLAGS="--remap-path-prefix=$HOME=~"
MACOSX_DEPLOYMENT_TARGET=$(plutil -extract LSMinimumSystemVersion raw res/mac/Info.plist)
export MACOSX_DEPLOYMENT_TARGET
targets="aarch64-apple-darwin x86_64-apple-darwin"
for target in $targets; do
    rustup target add "$target"
    cargo build --release --locked --target "$target" --package "$name"
done
binary="$app/Contents/MacOS/$name"
lipo -create -output "$binary" target/{aarch64,x86_64}-apple-darwin/release/"$name"
if grep -q "$HOME" "$binary"; then echo "The app contains the path of the home folder." >&2; exit 1; fi

# A project can have a separate icon for the Mac.
icon=res/mac/icon.png
[ -f "$icon" ] || icon=res/icon/icon.png
mkdir "$work/app.iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size "$icon" --out "$work/app.iconset/icon_${size}x$size.png" > /dev/null
    sips -z $((size * 2)) $((size * 2)) "$icon" --out "$work/app.iconset/icon_${size}x$size@2x.png" > /dev/null
done
iconutil -c icns "$work/app.iconset" -o "$app/Contents/Resources/app.icns"

cp res/mac/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

# Signed without an Apple account. macOS still asks before the first start, but doesn't call the app damaged.
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$out/$zip"
