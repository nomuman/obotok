#!/bin/bash
# Compile the same implementations used by the app against the macOS SDK.
set -euo pipefail
cd "$(dirname "$0")/../.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
xcrun --sdk macosx swiftc -parse-as-library -swift-version 5 -o "$temp/apple-checks" \
    iOS/Core/Logic/*.swift iOS/Core/PageReader.swift iOS/Backup/SealedBackup.swift \
    iOS/Family/FamilyImages.swift iOS/Tests/AppleChecks.swift
"$temp/apple-checks"
