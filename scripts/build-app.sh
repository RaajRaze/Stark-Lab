#!/bin/bash
# Builds "STARK LAB.app" into ./build.
#   ./scripts/build-app.sh            optimised build
#   ./scripts/build-app.sh --run      build, then launch
#   ./scripts/build-app.sh --debug    unoptimised build
set -euo pipefail
cd "$(dirname "$0")/.."

configuration=release
run=false
for argument in "$@"; do
    case "$argument" in
        --debug) configuration=debug ;;
        --run) run=true ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

swift build -c "$configuration" --product StarkLab
binaries="$(swift build -c "$configuration" --show-bin-path)"

app="build/STARK LAB.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$binaries/StarkLab" "$app/Contents/MacOS/StarkLab"

# macOS recognises an ad-hoc signed app only by its exact code, so after a change
# it looks like a new app and permissions have to be granted again. Signing with
# the same certificate each time keeps its identity. To create one, see "Keeping
# permissions across rebuilds" in README.md. Neither kind is for distribution.
identity="STARK LAB Local Signing"
identities="$(security find-identity -p codesigning)"
if [[ "$identities" == *"\"$identity\""* ]]; then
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
if $run; then
    open "$app"
fi
