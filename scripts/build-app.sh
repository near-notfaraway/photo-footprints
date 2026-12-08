#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 || "$1" != /* || "$1" != *.app ]]; then
    printf 'Usage: bash scripts/build-app.sh /absolute/path/PhotoFootprints.app\n' >&2
    exit 2
fi
output=$1
if [[ -e "$output" || -L "$output" ]]; then
    printf 'Output already exists; choose an unused .app path: %s\n' "$output" >&2
    exit 2
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
resource_dir="${PHOTO_FOOTPRINTS_CITY_RESOURCES:-$repo/Resources}"
runtime="$(mktemp -d "${TMPDIR:-/tmp/}photo-footprints-build.XXXXXX")"
printf 'Temporary build directory: %s\n' "$runtime"
cleanup() {
    rm -rf "$runtime"
    if [[ -e "$runtime" ]]; then
        printf 'Cleanup failed: %s\n' "$runtime" >&2
        return 1
    fi
    printf 'Removed temporary build directory: %s\n' "$runtime"
}
trap cleanup EXIT
export TMPDIR="$runtime/"
export CLANG_MODULE_CACHE_PATH="$runtime/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$runtime/modules"
sdk="$(xcrun --show-sdk-path)"

for arch in arm64 x86_64; do
    xcrun swift build --package-path "$repo" --configuration release \
        --product PhotoFootprints --triple "$arch-apple-macosx14.0" --sdk "$sdk" \
        --scratch-path "$runtime/$arch" --cache-path "$runtime/cache" \
        -Xswiftc -warnings-as-errors
done
app="$runtime/PhotoFootprints.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun lipo -create \
    "$runtime/arm64/arm64-apple-macosx/release/PhotoFootprints" \
    "$runtime/x86_64/x86_64-apple-macosx/release/PhotoFootprints" \
    -output "$app/Contents/MacOS/PhotoFootprints"
cp "$repo/Resources/Info.plist" "$app/Contents/Info.plist"
for resource in cities.sqlite city-sources.json CITY-DATA-LICENSES.md overture-attribution.html wof-source-readme.md; do
    cp "$resource_dir/$resource" "$app/Contents/Resources/$resource"
done
plutil -lint "$app/Contents/Info.plist"
xcrun lipo "$app/Contents/MacOS/PhotoFootprints" -verify_arch arm64 x86_64
codesign --force --sign - --identifier local.photo-footprints "$app"
codesign --verify --deep --strict --verbose=2 "$app"
mkdir -p "$(dirname "$output")"
mv "$app" "$output"
printf 'Built (not installed or launched): %s\n' "$output"
