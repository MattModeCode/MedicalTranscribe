#!/bin/bash
# Builds dist/MedicalTranscribe.app for Apple silicon and Intel.
# Set SIGN_IDENTITY to a "Developer ID Application" certificate to share the app; the default only suits this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/fetch-runtime.sh
APP=dist/MedicalTranscribe.app
build() { swift build -c release --product MedicalTranscribe --triple "$1-apple-macosx14.0" --scratch-path ".build/$1"; }
build arm64 & ARM=$!
build x86_64 & INTEL=$!
wait $ARM; wait $INTEL

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/{arm64,x86_64}/release/MedicalTranscribe -output "$APP/Contents/MacOS/MedicalTranscribe"
strip -x "$APP/Contents/MacOS/MedicalTranscribe"
cp App/Info.plist "$APP/Contents/"
cp App/AppIcon.icns THIRD-PARTY-NOTICES.txt "$APP/Contents/Resources/"
codesign --force --options runtime --entitlements App/MedicalTranscribe.entitlements --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" dist/MedicalTranscribe.zip
du -sh "$APP"
