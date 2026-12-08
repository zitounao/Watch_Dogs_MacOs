#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Builds "Watch_Dogs Launcher.app" into launcher/build/. It carries this repo's scripts, patches
# and version table, so the app works on its own once built.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
APP="$HERE/build/Watch_Dogs Launcher.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/repo"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos15.0 \
    "$HERE"/Sources/*.swift -o "$APP/Contents/MacOS/Launcher"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
[ -f "$HERE/AppIcon.icns" ] && cp "$HERE/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$ROOT/scripts" "$ROOT/patches" "$ROOT/tools" "$ROOT/versions.txt" "$APP/Contents/Resources/repo/"
codesign --force --sign - "$APP"
echo "Built: $APP"
