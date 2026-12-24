#!/bin/bash
# SwiftPM builds the MLX host code but not the packaged .metal kernels.
set -euo pipefail
cd "$(dirname "$0")/.."
src=.build/checkouts/mlx-swift/Source/Cmlx/mlx-generated/metal
out=${1:-.build/arm64-apple-macosx/release}
if [ ! -d "$src" ]; then
    echo "Run swift package resolve first." >&2
    exit 1
fi
mkdir -p "$out" .build/zq-metal
work="$(mktemp -d "$PWD/.build/zq-metal/XXXXXX")"
trap 'find "$work" -type f -delete; rmdir "$work"' EXIT
files=()
while IFS= read -r file; do
    files+=("$file")
done < <(find "$src" -name '*.metal' | LC_ALL=C sort)
[ "${#files[@]}" -gt 0 ] || { echo "Missing Metal kernels" >&2; exit 1; }
sdk=$(xcrun --sdk macosx --show-sdk-path)
signature=$({ xcodebuild -version; git -C .build/checkouts/mlx-swift rev-parse HEAD; shasum "$0"; } | shasum -a 256)
if [ -f "$out/mlx.metallib" ] && [ -e "$out/.mlx-version" ] && [ "$signature" = "$(cat "$out/.mlx-version")" ]; then
    exit 0
fi
for i in "${!files[@]}"; do
    xcrun --sdk macosx metal -isysroot "$sdk" -I "$src" -mmacosx-version-min=15.0 -std=metal3.2 -O2 -c "${files[$i]}" -o "$work/$i.air"
done
xcrun --sdk macosx metallib "$work"/*.air -o "$work/mlx.metallib"
mv "$work/mlx.metallib" "$out/mlx.metallib"
printf '%s\n' "$signature" > "$out/.mlx-version"
