#!/bin/zsh
# Checks a release zip: signature, architectures, version, no network code, and that it launches.
#   smoke-test.sh ../dist/Clearstage-<version>.zip
# Asks for no permission and changes no window. Uses a throwaway data folder.
set -e
ZIP="${1:A}"; DIR="$(mktemp -d)"; trap 'rm -rf "$DIR"' EXIT
[[ -f "$ZIP.sha256" ]] && (cd "${ZIP:h}" && shasum -a 256 -c "${ZIP:t}.sha256")
ditto -x -k "$ZIP" "$DIR"; APP="$DIR/Clearstage.app"; BIN="$APP/Contents/MacOS/Clearstage"
codesign --verify --strict --deep "$APP" && echo "signature: valid"
lipo "$BIN" -verify_arch arm64 x86_64 && echo "architectures: $(lipo -archs "$BIN")"
echo "version: $(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"), $(plutil -extract ClearstageRelease raw "$APP/Contents/Info.plist")"
if nm -u "$BIN" | grep -iE 'urlsession|nwconnection|cfsocket|cfstream|_socket$|_connect$'; then echo "found network code"; exit 1; fi
echo "network symbols: none"
if strings - "$BIN" | grep -q -- '--lab'; then echo "development code is in the release"; exit 1; fi
CLEARSTAGE_DATA_DIR="$DIR/data" "$BIN" & PID=$!
sleep 8
if ! kill -0 $PID 2>/dev/null; then echo "did not stay open"; exit 1; fi
kill $PID; wait $PID 2>/dev/null || true
echo "launch: stayed open for 8 seconds on macOS $(sw_vers -productVersion), $(uname -m)"
