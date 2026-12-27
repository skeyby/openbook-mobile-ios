#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
project=$(python3 -B AppStore/Demo/prepare.py)
xcodebuild -project "$project/OpenBook.xcodeproj" -scheme OpenBook -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$project/DerivedData" \
    ARCHS="$(uname -m)" build >&2
echo "$project/DerivedData/Build/Products/Debug-iphonesimulator/OpenBook.app"
