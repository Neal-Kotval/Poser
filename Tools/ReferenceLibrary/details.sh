#!/bin/sh
# Usage: details.sh    Needs macOS 27 with Apple Intelligence. Takes about 15 minutes for the whole library.
set -e
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
cp Tools/ReferenceLibrary/details.swift "$out/main.swift"
xcrun swiftc -O -suppress-warnings -swift-version 5 -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/lib/swift" \
    -L "$sdk/System/iOSSupport/usr/lib/swift" \
    Poser/ShotCoach.swift Poser/ShotAnalysis.swift Poser/ShotSpec.swift Poser/ShotSpecEstimator.swift \
    Poser/ShotGeometry.swift Poser/LiveCoach.swift Poser/PoseMatcher.swift Poser/PoseBody.swift Poser/PoseTutorial.swift \
    Poser/BodyReader.swift Poser/StickerCutout.swift Tools/ShotCoachEvaluation/stubs.swift "$out/main.swift" -o "$out/details"
"$out/details" Poser/PinterestLibrary
