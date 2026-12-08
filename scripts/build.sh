#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Builds Watch_Dogs for macOS from your own decrypted PS4 dump.
#
# Usage: scripts/build.sh --dump <game folder> --out <build folder> [--check] [--jobs N]
#   --dump   the extracted game folder (holds eboot.bin and sce_sys/param.sfo)
#   --out    where the toolchain and the game build go (needs about 6 GB free)
#   --check  only check the Mac and the dump, build nothing
#
# Steps: fetch PS4Recomp at the pinned commit, apply this repo's patches, build the ps4-recomp
# tool, recompile the game's eboot.bin into an app, and turn macOS Game Mode off for it.
# Lines starting with "@@" are progress markers the launcher reads.

set -euo pipefail

UPSTREAM_URL="https://github.com/wie-project/PS4Recomp.git"
UPSTREAM_COMMIT="a6173ba"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DUMP="" OUT="" CHECK_ONLY=0 JOBS="$(sysctl -n hw.ncpu)"
while [ $# -gt 0 ]; do
    case "$1" in
    --dump) DUMP="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --check) CHECK_ONLY=1; shift ;;
    -h | --help) sed -n '4,13p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
done

fail() { echo "@@error $*"; echo "ERROR: $*" >&2; exit 1; }
step() { echo "@@step $1 $2"; echo "=== [$1/6] $2 ==="; }

# ---------------------------------------------------------------- requirements
step 1 "Checking this Mac"
[ "$(uname -m)" = "arm64" ] || fail "An Apple Silicon Mac (M1 or newer) is required."
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MACOS_MAJOR" -ge 15 ] || fail "macOS 15 or newer is required (this Mac has $(sw_vers -productVersion))."
xcode-select -p >/dev/null 2>&1 || fail "Xcode Command Line Tools are missing: run  xcode-select --install"
command -v brew >/dev/null || fail "Homebrew is missing: see https://brew.sh"
missing=()
for tool in git go cmake ninja python3; do command -v "$tool" >/dev/null || missing+=("$tool"); done
for formula in freetype ffmpeg; do brew list --versions "$formula" >/dev/null 2>&1 || missing+=("$formula"); done
[ ${#missing[@]} -eq 0 ] || fail "Missing tools: ${missing[*]}. Install them with: brew install ${missing[*]}"
MEM_GB=$(( $(sysctl -n hw.memsize) / 1073741824 ))
[ "$MEM_GB" -ge 16 ] || echo "@@warn Only ${MEM_GB} GB of memory: 16 GB is recommended."

# ---------------------------------------------------------------- the dump
step 2 "Checking the game dump"
[ -n "$DUMP" ] || fail "No game folder given (--dump)."
[ -f "$DUMP/eboot.bin" ] || fail "No eboot.bin in $DUMP. Pick the extracted game folder (CUSAxxxxx)."
[ -f "$DUMP/sce_sys/param.sfo" ] || fail "No sce_sys/param.sfo in $DUMP."
IFS=$'\t' read -r TITLE_ID APP_VER TITLE < <(python3 -I "$REPO_ROOT/scripts/sfo.py" "$DUMP/sce_sys/param.sfo")
SHA="$(shasum -a 256 "$DUMP/eboot.bin" | cut -d' ' -f1)"
STATUS="$(awk -v h="$SHA" '$1 == h {print $2; exit}' "$REPO_ROOT/versions.txt")"
echo "@@game $TITLE_ID $APP_VER ${STATUS:-untested}"
NORM="$(printf '%s' "$TITLE" | LC_ALL=C tr -cd 'A-Za-z0-9' | tr 'a-z' 'A-Z')"
[ "$NORM" = "WATCHDOGS" ] || fail "This dump is \"$TITLE\" ($TITLE_ID), not Watch_Dogs."
if [ "$STATUS" = "tested" ]; then
    echo "Found $TITLE_ID v$APP_VER: tested."
else
    echo "@@warn $TITLE_ID v$APP_VER has not been tested. It may not start or may show glitches."
fi
[ "$CHECK_ONLY" = 1 ] && { echo "@@done check"; exit 0; }

[ -n "$OUT" ] || fail "No build folder given (--out)."
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
FREE_GB=$(( $(df -k "$OUT" | awk 'NR==2 {print $4}') / 1048576 ))
[ "$FREE_GB" -ge 6 ] || fail "Only ${FREE_GB} GB free in $OUT: the build needs about 6 GB."
MOUNT="$(df "$OUT" | awk 'NR==2 {for (i=9; i<=NF; i++) printf "%s%s", $i, (i<NF ? " " : "")}')"
if diskutil info "$MOUNT" 2>/dev/null | grep -q "Device Location: *External"; then
    echo "@@warn $OUT is on an external drive: the game will stutter running from it. Use a folder on the internal drive."
fi

# ---------------------------------------------------------------- toolchain
step 3 "Fetching PS4Recomp ($UPSTREAM_COMMIT)"
TC="$OUT/toolchain/PS4Recomp"
STAMP="$OUT/toolchain/.patched-$UPSTREAM_COMMIT-$(cat "$REPO_ROOT"/patches/*.patch | shasum | cut -c1-12)"
if [ ! -f "$STAMP" ]; then
    rm -rf "$OUT/toolchain"
    mkdir -p "$OUT/toolchain"
    git clone --quiet "$UPSTREAM_URL" "$TC"
    git -C "$TC" checkout --quiet "$UPSTREAM_COMMIT"
    git -C "$TC" submodule update --init --recursive --quiet
    git -C "$TC" apply "$REPO_ROOT/patches/ps4recomp.patch"
    git -C "$TC/3rdparty/libatrac9" apply "$REPO_ROOT/patches/libatrac9.patch"
    touch "$STAMP"
fi

step 4 "Building the recompiler"
[ -x "$TC/bin/ps4-recomp" ] || (cd "$TC" && ./scripts/build.sh)

# ---------------------------------------------------------------- game
step 5 "Recompiling the game (this takes a while)"
"$TC/bin/ps4-recomp" build "$DUMP" -o "$OUT/game" -j "$JOBS"
APP="$OUT/game/eboot.app"
[ -d "$APP" ] || fail "The build finished but $APP is missing."

step 6 "Finishing"
# macOS Game Mode halved the frame rate and caused hitches: drop the game's Game Mode opt-in and
# the games category (the per-app "prefers Game Mode disabled" setting alone was not enough).
PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :LSSupportsGameMode" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Set :LSApplicationCategoryType public.app-category.entertainment" "$PLIST" 2>/dev/null ||
    /usr/libexec/PlistBuddy -c "Add :LSApplicationCategoryType string public.app-category.entertainment" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier org.ps4recomp.$TITLE_ID.player" "$PLIST"
codesign --force --sign - "$APP" >/dev/null 2>&1 || fail "Could not re-sign $APP."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true
clang -fobjc-arc -framework Foundation "$REPO_ROOT/tools/game_mode_pref.m" -o "$OUT/toolchain/game_mode_pref"
"$OUT/toolchain/game_mode_pref" "$APP" set || echo "@@warn Could not turn Game Mode off for the app."
echo "$TITLE_ID $APP_VER $SHA" > "$OUT/game/.built-from"
echo "@@done $APP"
echo "Done: $APP"
