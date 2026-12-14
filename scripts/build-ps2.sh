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
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 -DiPSX2_REAL_DEVICE=ON
xcodebuild -project "$SRC/build-device/iPSX2.xcodeproj" \
  -scheme iPSX2 -sdk iphoneos -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$SRC/build-device/DerivedData" \
  -archivePath "$SRC/build-device/DualStation.xcarchive" \
  IPHONEOS_DEPLOYMENT_TARGET=18.0 CODE_SIGNING_ALLOWED=NO archive
APP=""
for BASE in "$SRC/build-device/DualStation.xcarchive/Products" "$SRC/build-device/DerivedData/Build/Intermediates.noindex/ArchiveIntermediates/iPSX2/IntermediateBuildFilesPath/UninstalledProducts/iphoneos" "$SRC/build-device/DerivedData/Build/Products" "$SRC/build-device/DerivedData" "$SRC/build-device"; do
  if [[ -d "$BASE" ]]; then
    while IFS= read -r CANDIDATE; do
      if [[ -f "$CANDIDATE/Info.plist" && -f "$CANDIDATE/iPSX2" ]] && lipo -verify_arch arm64 "$CANDIDATE/iPSX2"; then
        APP="$CANDIDATE"
        break
      fi
    done < <(find "$BASE" -type d -name 'iPSX2.app' -prune)
  fi
  [[ -z "$APP" ]] || break
done
if [[ -z "$APP" ]]; then
  echo "No ARM64 iPSX2 application bundle found"
  find "$SRC/build-device" -name '*.app' -print
  exit 1
fi
echo "Packaging $APP"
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
for LICENSE in COPYING.GPLv3 COPYING LICENSE LICENSE.md LICENSE.txt; do
  if [[ -f "$SRC/$LICENSE" ]]; then cp "$SRC/$LICENSE" "$OUT/$LICENSE"; fi
done
printf 'Upstream: https://github.com/iPSX2/iPSX2\nModifications: build script and display name.\n' > "$OUT/NOTICE.txt"
git -C "$SRC" submodule status --recursive > "$OUT/submodules.txt"
(cd "$OUT" && shasum -a 256 DualStation-PS2-unsigned.ipa > SHA256SUMS.txt)
echo "Unsigned IPA built. Device testing and signing are separate."
