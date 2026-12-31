#!/bin/bash
# Builds "build/Offstage.app" for this Mac. Needs Xcode, pnpm and an Apple Development certificate.
# release.sh runs it with its own app ID, certificate and folder.
set -euo pipefail
cd "$(dirname "$0")"
ID="${OFFSTAGE_ID:-com.local.meetdock}" SIGN="${OFFSTAGE_SIGN:-Apple Development}"
FINAL="build/Offstage.app"
APP="${OFFSTAGE_OUT:-build/next}/Offstage.app"   # replacing a running copy makes macOS drop its permissions mid-call
install_next() { [ -d "$APP" ] || { echo "No new build. Run ./build.sh first"; exit 1; }; rm -rf "$FINAL"; mv "$APP" "$FINAL"; pkill -x offstage-helper || true; echo "Built $FINAL"; }
if [ "${1:-}" = "--install" ]; then
    if pgrep -f "$PWD/$FINAL/Contents/MacOS/Offstage" >/dev/null; then echo "Quit Offstage first"; exit 1; fi
    install_next; exit
fi
(cd ui && pnpm install --frozen-lockfile --silent && pnpm build)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -R ui/dist "$APP/Contents/Resources/ui"
cp icon/AppIcon.icns "$APP/Contents/Resources/"   # drawn by icon/draw.swift
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx15.2 Sources/*.swift -o "$APP/Contents/MacOS/Offstage"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Offstage</string>
    <key>CFBundleDisplayName</key><string>Offstage</string>
    <key>CFBundleExecutable</key><string>Offstage</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>$(plutil -extract version raw ui/package.json)</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHumanReadableCopyright</key><string>© $(date +%Y) Ajmal K P</string>
    <key>LSMinimumSystemVersion</key><string>15.2</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# The helper, which macOS starts at login and keeps running. SMAppService turns it on.
swiftc -O -swift-version 5 -target arm64-apple-macosx15.2 Helper/main.swift Sources/MicUse.swift Sources/MicWatch.swift -o "$APP/Contents/MacOS/offstage-helper"
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/$ID.helper.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>Label</key><string>$ID.helper</string>
    <key>BundleProgram</key><string>Contents/MacOS/offstage-helper</string>
    <key>AssociatedBundleIdentifiers</key><string>$ID</string>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Background</string>
</dict></plist>
PLIST
STAMP=--timestamp=none; [[ "$SIGN" == "Developer ID"* ]] && STAMP=--timestamp   # Apple only notarizes with a timestamp
codesign --force --options runtime $STAMP --identifier "$ID.helper" --sign "$SIGN" "$APP/Contents/MacOS/offstage-helper"
codesign --force --options runtime $STAMP --sign "$SIGN" "$APP"
codesign --verify --deep --strict "$APP"
[ -n "${OFFSTAGE_OUT:-}" ] && { echo "Built $APP"; exit; }
if pgrep -f "$PWD/$FINAL/Contents/MacOS/Offstage" >/dev/null; then
    echo "Built $APP. Offstage is running: quit it, then run ./build.sh --install"
    exit
fi
install_next
