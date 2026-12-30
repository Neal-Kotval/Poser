#!/bin/sh
# Usage: run.sh [photo count] [photo folder]
#        run.sh pairs [photo count] [photo folder]
#        run.sh replay <recording or folder>
set -e
mode=
if [ "$1" = pairs ]; then mode=pairs; set -- "${2:-400}" "$3"; fi
if [ "$1" = replay ]; then mode=replay; set -- 0 "$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; fi
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" -I "$sdk/System/iOSSupport/usr/lib/swift" \
    -L "$sdk/System/iOSSupport/usr/lib/swift" \
    Poser/ShotCoach.swift Poser/ShotAnalysis.swift Poser/ShotSpec.swift Poser/ShotSpecEstimator.swift \
    Poser/ShotGeometry.swift Poser/LiveCoach.swift Poser/PoseMatcher.swift Poser/PoseBody.swift Poser/PoseTutorial.swift \
    Poser/BodyReader.swift Poser/StickerCutout.swift Tools/ShotCoachEvaluation/stubs.swift Tools/ShotCoachEvaluation/pairs.swift Tools/ShotCoachEvaluation/main.swift \
    -o "$out/evaluate"
xcrun coremlcompiler compile Poser/BodyPose.mlpackage "$out" --platform ios --deployment-target 26.0 > /dev/null
# A clone takes no space or time. The app would not find them through a link.
if [ "$mode" = pairs ] && [ -d Poser/BodyModels/BodyJoints.mlmodelc ]; then cp -cR Poser/BodyModels "$out/BodyModels"; fi
"$out/evaluate" "${2:-Poser/PinterestLibrary/images}" "${1:-40}" $mode
