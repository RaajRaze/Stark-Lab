#!/bin/bash
# Runs the unit tests with either Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

developer_dir="$(xcode-select -p)"
flags=()
if [[ "$developer_dir" == */CommandLineTools ]]; then
    # The Command Line Tools ship Swift Testing outside the default search paths.
    frameworks="$developer_dir/Library/Developer/Frameworks"
    libraries="$developer_dir/Library/Developer/usr/lib"
    flags=(
        -Xswiftc -F -Xswiftc "$frameworks"
        -Xlinker -F -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$libraries"
    )
fi

swift test ${flags[@]+"${flags[@]}"} "$@"
