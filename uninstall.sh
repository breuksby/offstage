#!/bin/bash
# Removes Offstage from this Mac: the app, its login helper, its settings and its permissions. The source stays.
cd "$(dirname "$0")" || exit 1
ID=com.local.meetdock APP="$PWD/build/Offstage.app" BIN="$PWD/build/Offstage.app/Contents/MacOS/Offstage"
pkill -f "^$BIN" && sleep 2          # quits normally, so moved windows go back
[ -x "$BIN" ] && "$BIN" --uninstall
pkill -x offstage-helper
tccutil reset Accessibility "$ID"
tccutil reset ScreenCapture "$ID"
rm -rf "$APP" "$PWD/build/next"
defaults delete "$ID" 2>/dev/null
rm -rf "$HOME/Library/Caches/$ID" "$HOME/Library/WebKit/$ID" "$HOME/Library/HTTPStorages/$ID" "$HOME/Library/Saved Application State/$ID.savedState"
rm -f "$HOME/Library/Preferences/$ID.plist"
echo "Offstage is removed. ./build.sh installs it again."
