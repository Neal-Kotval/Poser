#!/bin/sh
# Usage: run.sh [folder for the photos and drawings]
# Build the app in Xcode first, since this uses the asset names it leaves in DerivedData, or point SYMBOLS at them.
set -e
cd "$(dirname "$0")/../.."
folder="${1:-$HOME/Documents/poser-duo-test}"
mkdir -p "$folder/photos" "$folder/drawings"
grep -o '[a-z]*2017/[0-9]*' Tools/DuoEvaluation/photos.json | while read -r photo; do
    file="$folder/photos/$(basename "$photo").jpg"
    [ -s "$file" ] || curl -sf --max-time 30 -o "$file" "http://images.cocodataset.org/$photo.jpg"
done
symbols="${SYMBOLS:-$(ls -t "$HOME"/Library/Developer/Xcode/DerivedData/Poser-*/Build/Intermediates.noindex/Poser.build/*/Poser.build/DerivedSources/GeneratedAssetSymbols.swift | head -1)}"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# A copy, so editing the app meanwhile can't break the build.
cp Poser/*.swift "$out"
rm "$out"/PoserApp.swift "$out"/Firebase*.swift
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -O -suppress-warnings -parse-as-library -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/lib/swift" \
    -L "$sdk/System/iOSSupport/usr/lib/swift" \
    "$out"/*.swift Tools/ReferenceLibrary/without_firebase.swift "$symbols" Tools/DuoEvaluation/main.swift -o "$out/evaluate"
xcrun coremlcompiler compile Poser/BodyPose.mlpackage "$out" --platform ios --deployment-target 26.0 > /dev/null
cp -cR Poser/BodyModels "$out/BodyModels"
"$out/evaluate" Tools/DuoEvaluation/photos.json "$folder" Poser/PinterestLibrary
