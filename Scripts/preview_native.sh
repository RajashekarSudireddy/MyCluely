#!/bin/bash
# Render the real interface with fake capture and in-memory credentials.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"
PREVIEW_DIR="$DIR/.tmp/native-preview"
STAGING_DIR=$(mktemp -d /private/tmp/mycluely-native-preview.XXXXXX)
APP_DIR="$STAGING_DIR/MyCluelyPreview.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$PREVIEW_DIR/screenshots"
if [ -f "Resources/GoogleService-Info.plist" ]; then
    cp Resources/GoogleService-Info.plist "$APP_DIR/Contents/Resources/GoogleService-Info.plist"
fi
if [ -f "firebase.json" ]; then
    cp firebase.json "$APP_DIR/Contents/Resources/firebase.json"
fi
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.mycluely.native-preview</string>
<key>CFBundleName</key><string>MyCluely Preview</string>
<key>CFBundleExecutable</key><string>native-preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
SWIFT_SOURCES=()
while IFS= read -r source; do SWIFT_SOURCES+=("$source"); done < <(find Sources -name '*.swift' ! -name Main.swift | sort)
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$PREVIEW_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/NativePreview.swift -o "$APP_DIR/Contents/MacOS/native-preview"
xattr -cr "$APP_DIR"
codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
printf '%s\n' "$APP_DIR" > "$PREVIEW_DIR/app-path.txt"
PREVIEW_ARGS=("$PREVIEW_DIR/screenshots")
rm -f "$PREVIEW_DIR/result.txt" "$PREVIEW_DIR/stdout.log" "$PREVIEW_DIR/stderr.log" "$PREVIEW_DIR/open.err"
if [ "${1:-}" = "--interactive" ]; then
    PREVIEW_ARGS+=("--interactive")
    if ! open -n "$APP_DIR" --stdout "$PREVIEW_DIR/stdout.log" --stderr "$PREVIEW_DIR/stderr.log" --args "${PREVIEW_ARGS[@]}" 2>"$PREVIEW_DIR/open.err"; then
        if grep -Eq -- "-10827|kLSNoExecutableErr" "$PREVIEW_DIR/open.err"; then
            "$APP_DIR/Contents/MacOS/native-preview" "${PREVIEW_ARGS[@]}" >"$PREVIEW_DIR/stdout.log" 2>"$PREVIEW_DIR/stderr.log" &
        else
            cat "$PREVIEW_DIR/open.err" >&2
            exit 1
        fi
    fi
else
    CHILD_STATUS=0
    if ! open -n -W "$APP_DIR" --stdout "$PREVIEW_DIR/stdout.log" --stderr "$PREVIEW_DIR/stderr.log" --args "${PREVIEW_ARGS[@]}" 2>"$PREVIEW_DIR/open.err"; then
        if grep -Eq -- "-10827|kLSNoExecutableErr" "$PREVIEW_DIR/open.err"; then
            "$APP_DIR/Contents/MacOS/native-preview" "${PREVIEW_ARGS[@]}" >"$PREVIEW_DIR/stdout.log" 2>"$PREVIEW_DIR/stderr.log" || CHILD_STATUS=$?
        else
            cat "$PREVIEW_DIR/open.err" >&2
            exit 1
        fi
    fi
    [ -f "$PREVIEW_DIR/stdout.log" ] && cat "$PREVIEW_DIR/stdout.log"
    [ -f "$PREVIEW_DIR/stderr.log" ] && cat "$PREVIEW_DIR/stderr.log" >&2
    if [ "$CHILD_STATUS" -ne 0 ] || [ ! -f "$PREVIEW_DIR/result.txt" ] || [ "$(cat "$PREVIEW_DIR/result.txt")" != "PASS" ]; then
        echo "FAIL: Native preview did not complete its layout checks." >&2
        exit 1
    fi
fi
echo "Native preview: $APP_DIR"
echo "Screenshots: $PREVIEW_DIR/screenshots"
