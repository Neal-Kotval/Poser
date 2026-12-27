#!/bin/sh
# Usage: run.sh [photo count] [photo folder]
set -e
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/lib/swift" \
    -L "$sdk/System/iOSSupport/usr/lib/swift" \
    Poser/ShotCoach.swift Poser/ShotAnalysis.swift Poser/ShotSpec.swift Poser/ShotSpecEstimator.swift \
    Poser/ShotGeometry.swift Poser/LiveCoach.swift Poser/PoseMatcher.swift Tools/ShotCoachEvaluation/main.swift \
    -o "$out/evaluate"
"$out/evaluate" "${2:-Poser/PinterestLibrary/images}" "${1:-40}"
