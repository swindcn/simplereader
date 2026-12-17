#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="${HOME}/Library/Developer/Xcode/DerivedData"
exec xcodebuild -project PiperLab.xcodeproj -scheme PiperLab \
    -derivedDataPath "$cache/PiperLab" \
    -clonedSourcePackagesDirPath "$cache/PiperLabSourcePackages" "$@"
