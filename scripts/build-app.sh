#!/bin/bash
# Builds "STARK LAB.app" into ./build.
#   ./scripts/build-app.sh            optimised build
#   ./scripts/build-app.sh --run      build, then launch
#   ./scripts/build-app.sh --debug    unoptimised build
#   ./scripts/build-app.sh --distribution   build for sharing: dist/STARK LAB.app and a zip,
#                                     signed without anyone's personal certificate
set -euo pipefail
cd "$(dirname "$0")/.."

configuration=release
run=false
distribution=false
for argument in "$@"; do
    case "$argument" in
        --debug) configuration=debug ;;
        --run) run=true ;;
        --distribution) distribution=true ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

swift build -c "$configuration" --product StarkLab
binaries="$(swift build -c "$configuration" --show-bin-path)"

if $distribution; then app="dist/STARK LAB.app"; else app="build/STARK LAB.app"; fi
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# The 3D reactor page and its bundled Three.js (built from Reactor3D/, checked in so Node isn't needed).
cp -R Resources/Reactor3D "$app/Contents/Resources/Reactor3D"
cp "$binaries/StarkLab" "$app/Contents/MacOS/StarkLab"

# macOS recognises an ad-hoc signed app only by its exact code, so after a change
# it looks like a new app and permissions have to be granted again. Signing with
# the same certificate each time keeps its identity. To create one, see "Keeping
# permissions across rebuilds" in README.md. Neither kind is for distribution.
identity="STARK LAB Local Signing"
identities="$(security find-identity -p codesigning)"
if $distribution; then
    # A shared build carries no personal certificate. It is ad-hoc signed, and Apple has not
    # checked it, so macOS asks the person opening it to allow it once (see README.md).
    codesign --force --sign - "$app"
    echo "Signed ad-hoc for sharing."
elif [[ "$identities" == *"\"$identity\""* ]]; then
    # If this fails, the build stops rather than quietly signing another way.
    codesign --force --sign "$identity" "$app"
    echo "Signed with \"$identity\"."
else
    codesign --force --sign - "$app"
    echo "No \"$identity\" certificate found, so this build is ad-hoc signed."
    echo "macOS may ask for permissions again after code changes."
fi
codesign --verify --strict "$app"

echo "Built $app"

if $distribution; then
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
    architecture="$(lipo -archs "$app/Contents/MacOS/StarkLab")"
    archive="dist/STARK-LAB-$version-mac.zip"
    rm -f "$archive"
    # ditto keeps the signature and attributes intact, which a plain zip may not.
    ditto -c -k --keepParent "$app" "$archive"
    echo "Packed $archive ($architecture, $(du -h "$archive" | cut -f1))"
    echo "SHA-256: $(shasum -a 256 "$archive" | cut -d' ' -f1)"
fi

if $run; then
    open "$app"
fi
