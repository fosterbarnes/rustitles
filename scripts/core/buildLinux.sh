#!/usr/bin/env bash
# Makes a .deb and an AppImage for x64: buildLinux.sh <name> <version> <deb file> <AppImage file>.
# It needs podman and builds in a Debian container, so the result is the same on every Linux system.
set -euo pipefail
cd "$(dirname "$0")/../.."
name=$1 version=$2 deb=$3 appimage=$4

if [ ! -f /run/.containerenv ]; then
    podman build --quiet --platform linux/amd64 --tag app-build --file scripts/core/linux.Containerfile scripts/core
    # The volume keeps downloaded crates for the next build.
    exec podman run --rm --platform linux/amd64 --volume "$PWD:/src" --volume app-build-cargo:/opt/cargo/registry \
        --workdir /src app-build bash scripts/core/buildLinux.sh "$@"
fi

out="$PWD/publish/build/linux"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"
mkdir -p "$out"
cargo build --release --locked --package "$name"
cargo deb --package "$name" --no-build --deb-version "$version" --output "$out/$deb"

# linuxdeploy is a fixed version. Its hash is checked every time.
tool=target/linuxdeploy.AppImage
hash=c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d
if ! echo "$hash  $tool" | sha256sum --check --status 2> /dev/null; then
    curl -fsSL --retry 3 https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-x86_64.AppImage -o "$tool"
    echo "$hash  $tool" | sha256sum --check --status || { echo "The linuxdeploy download is not the expected file." >&2; exit 1; }
fi
# On ARM machines the emulator refuses files with the AppImage mark in bytes 8 to 10. The tool works without it.
cp "$tool" "$work/linuxdeploy"
dd if=/dev/zero of="$work/linuxdeploy" bs=1 seek=8 count=3 conv=notrunc status=none
chmod +x "$work/linuxdeploy"
cp res/icon/icon256.png "$work/$name.png"
APPIMAGE_EXTRACT_AND_RUN=1 LDAI_NO_APPSTREAM=1 LDAI_OUTPUT="$out/$appimage" "$work/linuxdeploy" --appdir "$work/AppDir" \
    --executable "target/release/$name" --desktop-file "res/linux/$name.desktop" --icon-file "$work/$name.png" --output appimage
