#!/bin/bash
# Makes a release that opens on any Mac: signed with Developer ID, notarized by Apple, and zipped.
#   ./release.sh --check     builds and packs it with the development certificate, to test this script. Changes nothing else.
#   ./release.sh             the real one. Has Apple notarize it and leaves the zip in build/release.
#   ./release.sh --publish   tags the version, uploads that zip to GitHub, and updates the cask in breuksby/homebrew-tap.
#                            Installed copies find the new version through appcast.xml, which is uploaded with the zip.
# Needs Xcode signed in to the Apple developer account (Settings, Accounts). Xcode then signs with a Developer ID key
# that Apple keeps, and sends the app to Apple, so no certificate or password has to be set up on this Mac.
# Updates are signed with the key "offstage" in this Mac's Keychain. Without it, installed copies refuse new versions, so keep a backup:
#   build/sparkle-2.11.2/bin/generate_keys --account offstage -x <file>
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(plutil -extract version raw ui/package.json) OUT=build/release MODE="${1:-}" ID=com.ajmalkp.offstage TEAM=ZUDXDNG6AK
REPO=https://github.com/breuksby/offstage CAST=build/release/cast
APP="$OUT/Offstage.app" ZIP="$OUT/Offstage-$VERSION-arm64.zip"
notes() { awk -v v="## $VERSION" '$0 == v { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md; }
# The list installed copies read. It names the zip, its signature and what is new.
appcast() {
    mkdir -p "$CAST"; cp "$ZIP" "$CAST/"; notes > "$CAST/$(basename "$ZIP" .zip).md"
    build/sparkle-2.11.2/bin/generate_appcast --account offstage --embed-release-notes --download-url-prefix "$REPO/releases/download/v$VERSION/" --link "$REPO" "$CAST"
    grep -q "edSignature=" "$CAST/appcast.xml" || stop "The update list is not signed."
}
stop() { echo "$1" >&2; exit 1; }
sha() { shasum -a 256 "$ZIP" | cut -d' ' -f1; }
clean() { [ -z "$(git status --porcelain)" ] || stop "Commit your changes first, so the release matches its tag."; }

case "$MODE" in ""|--check|--publish) ;; *) stop "Use --check, --publish or nothing." ;; esac
if [ "$MODE" = --publish ]; then
    clean
    [ -f "$ZIP" ] || stop "Run ./release.sh first."
    xcrun stapler validate -q "$APP" || stop "This build is not notarized."
    [ -f "$CAST/appcast.xml" ] && cmp -s "$ZIP" "$CAST/$(basename "$ZIP")" || stop "The update list does not match the zip. Run ./release.sh again."
    git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && stop "v$VERSION is out already. Raise the version in ui/package.json."
    git tag "v$VERSION"; git push origin HEAD "v$VERSION"
    gh release create "v$VERSION" "$ZIP" "$CAST/appcast.xml" --title "Offstage $VERSION" --notes "See [CHANGELOG.md](https://github.com/breuksby/offstage/blob/main/CHANGELOG.md)."
    # The cask comes last, so brew never points to a zip that is not there yet.
    TAP=build/tap
    [ -d "$TAP/.git" ] || gh repo clone breuksby/homebrew-tap "$TAP"
    git -C "$TAP" pull -q --ff-only
    sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$(sha)\"/" "$TAP/Casks/offstage.rb"
    grep -q auto_updates "$TAP/Casks/offstage.rb" || sed -i '' "s/^  depends_on arch: :arm64/  auto_updates true\\n&/" "$TAP/Casks/offstage.rb"   # Offstage updates itself
    git -C "$TAP" -c user.email="$(git config user.email)" commit -qam "Offstage $VERSION"
    git -C "$TAP" push -q origin HEAD
    echo "Published. Install it with: brew install breuksby/tap/offstage"
    exit
fi
[ "$MODE" = --check ] || clean
[ -n "$(notes | tr -d '[:space:]')" ] || stop "CHANGELOG.md has nothing under \"## $VERSION\"."
rm -rf "${OUT:?}"; mkdir -p "$OUT"
OFFSTAGE_ID="$ID" OFFSTAGE_OUT="$OUT" OFFSTAGE_FEED="$REPO/releases/latest/download/appcast.xml" ./build.sh
pack() { rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"; }
if [ "$MODE" = --check ]; then pack; appcast; echo "Packed $ZIP, $(sha). Not notarized, so do not share it."; exit; fi

# Xcode only signs and notarizes archives, so the app is put in one.
ARC="$OUT/Offstage.xcarchive"
mkdir -p "$ARC/Products/Applications"; mv "$APP" "$ARC/Products/Applications/"
cat > "$ARC/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>ApplicationProperties</key><dict>
        <key>ApplicationPath</key><string>Applications/Offstage.app</string>
        <key>Architectures</key><array><string>arm64</string></array>
        <key>CFBundleIdentifier</key><string>$ID</string>
        <key>CFBundleShortVersionString</key><string>$VERSION</string>
        <key>CFBundleVersion</key><string>$(plutil -extract CFBundleVersion raw "$ARC/Products/Applications/Offstage.app/Contents/Info.plist")</string>
        <key>SigningIdentity</key><string>Apple Development</string>
        <key>Team</key><string>$TEAM</string>
    </dict>
    <key>ArchiveVersion</key><integer>2</integer>
    <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
    <key>Name</key><string>Offstage</string>
    <key>SchemeName</key><string>Offstage</string>
</dict></plist>
PLIST
cat > "$OUT/upload.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$TEAM</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARC" -exportOptionsPlist "$OUT/upload.plist" -exportPath "$OUT/upload" -allowProvisioningUpdates > "$OUT/upload.txt" 2>&1 || { tail -15 "$OUT/upload.txt"; stop "Xcode could not send it to Apple."; }
echo "Sent to Apple. This usually takes a few minutes, the first time longer."
for _ in $(seq 360); do
    xcodebuild -exportNotarizedApp -archivePath "$ARC" -exportPath "$OUT" > "$OUT/notary.txt" 2>&1 && break
    sleep 20
done
[ -d "$APP" ] || { tail -5 "$OUT/notary.txt"; stop "No notarized app after 2 hours. Xcode's Organizer shows why."; }
xcrun stapler validate -q "$APP"; spctl --assess --type execute --verbose "$APP"
pack; appcast
echo "Ready: $ZIP. Test it, then run ./release.sh --publish"
