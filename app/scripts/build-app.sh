#!/bin/zsh
# Builds Clearstage.app.
#   build-app.sh            release build, universal, zipped into ../dist
#   build-app.sh lab        development build with the self-test and demo recorder
# Work happens in ~/Library/Caches because code signing and SwiftPM both need a
# file system with symlinks and extended attributes (external exFAT drives have neither).
set -e
cd "$(dirname "$0")/.."
MODE=${1:-release}
VERSION=0.1.0            # numbers only, as macOS requires
LABEL="Alpha 1"          # shown in Settings; the release name on GitHub
TAG=0.1.0-alpha.1        # used for the zip and the git tag
OUT="$HOME/Library/Caches/clearstage-out/$MODE"; APP="$OUT/Clearstage.app"
SCRATCH="$HOME/Library/Caches/clearstage-ui"
if [[ $MODE == lab ]]; then
  swift build --scratch-path "$SCRATCH-lab" --product Clearstage -Xswiftc -DLAB
  BIN="$(swift build --scratch-path "$SCRATCH-lab" --show-bin-path)/Clearstage"
else
  for a in arm64 x86_64; do swift build -c release --scratch-path "$SCRATCH-$a" --triple $a-apple-macosx14.0 --product Clearstage; done
  BIN="$OUT/Clearstage-universal"; mkdir -p "$OUT"
  lipo -create "$SCRATCH"-{arm64,x86_64}/*-apple-macosx/release/Clearstage -output "$BIN"
fi
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Clearstage"
cat Resources/Clearstage.icns > "$APP/Contents/Resources/Clearstage.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.clearstage.Clearstage</string>
<key>CFBundleName</key><string>Clearstage</string>
<key>CFBundleDisplayName</key><string>Clearstage</string>
<key>CFBundleExecutable</key><string>Clearstage</string>
<key>CFBundleIconFile</key><string>Clearstage</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>1</string>
<key>ClearstageRelease</key><string>$LABEL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Open source under the MIT License.</string>
</dict></plist>
P
xattr -cr "$APP"
if [[ -n $SIGN_IDENTITY ]]; then
  codesign --force --options runtime --timestamp -s "$SIGN_IDENTITY" "$APP"
elif [[ $MODE == lab ]]; then
  # A name-only requirement keeps permission grants across rebuilds. Development only:
  # any binary claiming this identifier would satisfy it.
  codesign --force -s - -r='designated => identifier "app.clearstage.Clearstage"' "$APP"
else
  codesign --force --options runtime -s - "$APP"
fi
codesign --verify --strict "$APP"
if [[ $MODE == release ]]; then
  mkdir -p ../dist; ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "../dist/Clearstage-$TAG.zip"
  (cd ../dist && shasum -a 256 "Clearstage-$TAG.zip" > "Clearstage-$TAG.zip.sha256")
fi
echo "$APP"
