#!/bin/zsh
# Builds and starts/stops the stand-in apps.  fixtures.sh start [--with-desktop] | stop
set -e
cd "$(dirname $0)/.."
OUT="$HOME/Library/Caches/clearstage-fixtures"; B="${SCRATCH:-$HOME/Library/Caches/clearstage-ui}"
if [[ $1 == stop ]]; then pkill -f clearstage-fixtures/ || true; exit 0; fi
swift build --scratch-path "$B" --product Fixture 2>&1 | tail -1
bin="$(swift build --scratch-path "$B" --show-bin-path)/Fixture"
rm -rf "$OUT"; mkdir -p "$OUT"
typeset -a apps; apps=(budget:Ledger notes:Jotter mail:Postbox roadmap:Planner chat:Banter)
[[ $2 == --with-desktop ]] && apps=(desktop:Desktop $apps)
for a in $apps; do k=${a%%:*}; n=${a##*:}; d="$OUT/$n.app/Contents"; mkdir -p "$d/MacOS" "$d/Resources"; cp "$bin" "$d/MacOS/$n"
  [[ -f Resources/fixtures/$k.icns ]] && cp Resources/fixtures/$k.icns "$d/Resources/icon.icns"
  cat > "$d/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.clearstage.fixture.$k</string><key>CFBundleName</key><string>$n</string><key>CFBundleExecutable</key><string>$n</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleIconFile</key><string>icon</string><key>FixtureKind</key><string>$k</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
  codesign -f -s - "$OUT/$n.app" 2>/dev/null; open -g "$OUT/$n.app"; sleep 0.35; done
echo "started: $apps"
