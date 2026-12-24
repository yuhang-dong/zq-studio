#!/bin/bash
# Build from a locked SwiftPM graph on Apple Silicon with the Xcode Metal toolchain.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$(uname -m)" != arm64 ]; then
    echo "ZQStudio requires a native Apple Silicon environment." >&2
    exit 1
fi
swift build -c release --disable-automatic-resolution -j 6
bin="$PWD/.build/arm64-apple-macosx/release"
bash Scripts/build-metal.sh "$bin"
mkdir -p dist .build/packaging
stage="$(mktemp -d "$PWD/.build/packaging/XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/ZQStudio.app"
mac="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$mac" "$resources/Notices"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
swift Scripts/make-icon.swift Resources/ZQStudio.svg "$stage/ZQStudio.iconset"
iconutil -c icns -o "$resources/ZQStudio.icns" "$stage/ZQStudio.iconset"
cp "$stage/ZQMark.png" "$bin/mlx.metallib" "$resources/"
for language in en zh-Hans zh-Hant ja ru; do
    table="Sources/ZQCore/Resources/$language.lproj/Localizable.strings"
    plutil -lint "$table"
    mkdir -p "$resources/$language.lproj"
    cp "$table" "$resources/$language.lproj/"
done
for component in "$bin"/*.bundle; do
    [ "$(basename "$component")" != ZQStudio_ZQCore.bundle ] || continue
    [ ! -d "$component" ] || ditto "$component" "$resources/$(basename "$component")"
done
# Include notices for embedded C/C++ code as well as the Swift packages.
while IFS= read -r -d '' license; do
    relative=${license#.build/checkouts/}
    cp "$license" "$resources/Notices/${relative//\//-}"
done < <(find .build/checkouts -name .git -prune -o -type f \
    \( -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) -print0)
for program in ZQStudio zqstudio-worker zqstudio-mcp; do
    install -m 755 "$bin/$program" "$mac/$program"
    strip -S "$mac/$program"
done
python3 Scripts/swift_runtime.py --embed "$app"
for program in zqstudio-worker zqstudio-mcp; do
    codesign --force --sign - --identifier "studio.zq.$program" --timestamp=none "$mac/$program"
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
# Publish a fully signed directory instead of overlaying an older installation.
if [ -e dist/ZQStudio.app ]; then
    swift -e 'import Foundation
        let old = URL(fileURLWithPath:"dist/ZQStudio.app")
        let fresh = URL(fileURLWithPath:CommandLine.arguments[1])
        guard !((try old.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink ?? false),
              Bundle(url: old)?.bundleIdentifier == "studio.zq.ZQStudio" else {
            throw CocoaError(.fileWriteFileExists)
        }
        _ = try FileManager.default.replaceItemAt(old, withItemAt: fresh)' "$app"
else
    mv "$app" dist/ZQStudio.app
fi
printf '\nBuilt %s/dist/ZQStudio.app\n' "$PWD"
