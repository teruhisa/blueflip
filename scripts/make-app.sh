#!/usr/bin/env bash
# Builds BlueFlip in release mode and wraps it into build/BlueFlip.app with embedded Sparkle.framework.
#
# Usage:
#   ./scripts/make-app.sh [--universal] [--version <shortVersion>] [--build <buildNumber>] \
#                         [--feed-url <url>] [--public-ed-key <base64>]
#
# Optional environment variables:
#   CODESIGN_IDENTITY      Code-signing identity (defaults to "-" for ad-hoc signing)
#   SPARKLE_PUBLIC_ED_KEY  Fallback Ed25519 public key if --public-ed-key is not passed
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0
SHORT_VERSION=""
BUILD_NUMBER=""
FEED_URL=""
PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --version)
            SHORT_VERSION="$2"
            shift 2
            ;;
        --build)
            BUILD_NUMBER="$2"
            shift 2
            ;;
        --feed-url)
            FEED_URL="$2"
            shift 2
            ;;
        --public-ed-key)
            PUBLIC_ED_KEY="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

BUILD_ARGS=(-c release)
if [[ "$UNIVERSAL" -eq 1 ]]; then
    BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi

swift build "${BUILD_ARGS[@]}"
BIN="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/BlueFlip"

SPARKLE_FRAMEWORK="$(find .build/artifacts -path '*/macos-*/Sparkle.framework' -type d | head -n 1 || true)"
if [[ -z "$SPARKLE_FRAMEWORK" || ! -d "$SPARKLE_FRAMEWORK" ]]; then
    echo "Error: Could not locate Sparkle.framework under .build/artifacts" >&2
    exit 1
fi

if [[ ! -f Resources/AppIcon.icns && -x scripts/generate-icon.swift ]]; then
    ./scripts/generate-icon.swift
fi

APP=build/BlueFlip.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

cp "$BIN" "$APP/Contents/MacOS/BlueFlip"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Preserve symlinks and bundle metadata inside Sparkle.framework.
ditto "$SPARKLE_FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"

# Stamp optional version / Sparkle overrides into the bundled Info.plist.
PLIST="$APP/Contents/Info.plist"
set_plist_string() {
    local key="$1"
    local val="$2"
    if /usr/libexec/PlistBuddy -c "Print :$key" "$PLIST" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :$key $val" "$PLIST"
    else
        /usr/libexec/PlistBuddy -c "Add :$key string $val" "$PLIST"
    fi
}

if [[ -n "$SHORT_VERSION" ]]; then
    set_plist_string CFBundleShortVersionString "$SHORT_VERSION"
fi
if [[ -n "$BUILD_NUMBER" ]]; then
    set_plist_string CFBundleVersion "$BUILD_NUMBER"
fi
if [[ -n "$FEED_URL" ]]; then
    set_plist_string SUFeedURL "$FEED_URL"
fi
if [[ -n "$PUBLIC_ED_KEY" ]]; then
    set_plist_string SUPublicEDKey "$PUBLIC_ED_KEY"
fi

# Ensure @executable_path/../Frameworks rpath is present on the main binary.
if ! otool -l "$APP/Contents/MacOS/BlueFlip" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/BlueFlip"
fi

# Sign inside-out: Sparkle nested XPCs & helpers -> Sparkle.framework -> BlueFlip.app.
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

BUNDLED_SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for target in \
    "$BUNDLED_SPARKLE/Versions/B/XPCServices/Installer.xpc" \
    "$BUNDLED_SPARKLE/Versions/B/XPCServices/Downloader.xpc" \
    "$BUNDLED_SPARKLE/Versions/B/Autoupdate" \
    "$BUNDLED_SPARKLE/Versions/B/Updater.app" \
    "$BUNDLED_SPARKLE" \
    "$APP"
do
    if [[ -e "$target" ]]; then
        codesign "${SIGN_ARGS[@]}" "$target"
    fi
done

echo "Built $APP ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST") build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST"))"
echo "Install with: rm -rf /Applications/BlueFlip.app && ditto $APP /Applications/BlueFlip.app"
