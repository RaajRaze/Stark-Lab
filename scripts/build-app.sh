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
cp "$binaries/StarkLab" "$app/Contents/MacOS/StarkLab"

# Ad-hoc signature: enough to run on this Mac, not for distribution.
codesign --force --sign - "$app"

echo "Built $app"
if $run; then
    open "$app"
fi
