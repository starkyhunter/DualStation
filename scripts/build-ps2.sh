#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/upstream-ps2"
OUT="$ROOT/output"
REF="${PS2_REF:-v1.0.0}"
git clone --recursive https://github.com/iPSX2/iPSX2.git "$SRC"
git -C "$SRC" checkout "$REF"
git -C "$SRC" submodule update --init --recursive
mkdir -p "$OUT"
git -C "$SRC" rev-parse HEAD > "$OUT/source-commit.txt"
# Build the native upstream core, not a frontend simulation.
cmake -S "$SRC/cpp" -B "$SRC/build-device" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DiPSX2_REAL_DEVICE=ON
xcodebuild -project "$SRC/build-device/iPSX2.xcodeproj" \
  -scheme iPSX2 -sdk iphoneos -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$SRC/build-device/DualStation.xcarchive" \
  CODE_SIGNING_ALLOWED=NO archive
APP="$(find "$SRC/build-device/DualStation.xcarchive/Products/Applications" -maxdepth 1 -name '*.app' -type d -print -quit)"
test -n "$APP"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/DualStation.app"
PLIST="$STAGE/Payload/DualStation.app/Info.plist"
# Keep the upstream bundle identifier for JIT compatibility. Sideloading tools may change it.
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName DualStation' "$PLIST" || /usr/libexec/PlistBuddy -c 'Add :CFBundleDisplayName string DualStation' "$PLIST"
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
lipo -verify_arch arm64 "$STAGE/Payload/DualStation.app/$EXE"
(cd "$STAGE" && zip -qry -y "$OUT/DualStation-PS2-unsigned.ipa" Payload)
unzip -tq "$OUT/DualStation-PS2-unsigned.ipa"
# Preserve the corresponding upstream source revision and our build instructions.
cp "$SRC/COPYING.GPLv3" "$OUT/COPYING.GPLv3"
git -C "$SRC" submodule status --recursive > "$OUT/submodules.txt"
(cd "$OUT" && shasum -a 256 DualStation-PS2-unsigned.ipa > SHA256SUMS.txt)
echo "Unsigned IPA built. Device testing and signing are separate."
