#!/bin/bash
# Native AppKit tests with injected views. No credentials, audio, or provider calls.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"
TEST_DIR=$(mktemp -d /private/tmp/mycluely-window-tests.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
APP_DIR="$TEST_DIR/WindowTests.app"
mkdir -p "$APP_DIR/Contents/MacOS"
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>com.mycluely.window-tests</string>
    <key>CFBundleName</key><string>MyCluely Window Tests</string>
    <key>CFBundleExecutable</key><string>window-tests</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
# Each temporary path is a separate fixture app. Avoid stale Launch Services
# registrations from earlier bundles removed by the cleanup trap.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.mycluely.window-tests.${TEST_DIR##*.}" "$APP_DIR/Contents/Info.plist"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI \
    Sources/UI/AppWindowCoordinator.swift Tests/AppWindowCoordinatorTests.swift \
    -o "$APP_DIR/Contents/MacOS/window-tests"
codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
TEST_ARGUMENTS=("$TEST_DIR/result")
case "${MYCLUELY_WINDOW_TEST_DRIVER:-internal}" in
    internal) ;;
    external)
        TEST_ARGUMENTS+=("--external-minimize")
        if [ -n "${MYCLUELY_WINDOW_TEST_MANIFEST:-}" ]; then
            # The running fixture writes this path atomically only when ready.
            rm -f "$MYCLUELY_WINDOW_TEST_MANIFEST"
            TEST_ARGUMENTS+=("$MYCLUELY_WINDOW_TEST_MANIFEST")
        fi
        ;;
    *)
        echo "FAIL: Window test driver must be internal or external." >&2
        exit 1
        ;;
esac
# Launch Services supplies the Dock and native application lifecycle.
# In sandboxed/headless environments where open fails with -10827, fall back to the signed binary.
CHILD_STATUS=0
if ! open -n -W "$APP_DIR" --stdout "$TEST_DIR/stdout" --stderr "$TEST_DIR/stderr" \
    --args "${TEST_ARGUMENTS[@]}" 2>"$TEST_DIR/open.err"; then
    if grep -Eq -- "-10827|kLSNoExecutableErr" "$TEST_DIR/open.err"; then
        "$APP_DIR/Contents/MacOS/window-tests" "${TEST_ARGUMENTS[@]}" >"$TEST_DIR/stdout" 2>"$TEST_DIR/stderr" || CHILD_STATUS=$?
    else
        cat "$TEST_DIR/open.err" >&2
        exit 1
    fi
fi
[ -f "$TEST_DIR/stdout" ] && cat "$TEST_DIR/stdout"
[ -f "$TEST_DIR/stderr" ] && cat "$TEST_DIR/stderr" >&2
if [ "$CHILD_STATUS" -ne 0 ] || [ ! -f "$TEST_DIR/result" ] || [ "$(cat "$TEST_DIR/result")" != "PASS" ]; then
    echo "FAIL: Native window tests did not complete successfully." >&2
    exit 1
fi
