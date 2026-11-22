#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$DIR/build/MyCluely.app"

if [ ! -d "$APP_DIR" ]; then
    echo "App bundle not found. Building first..."
    bash "$DIR/Scripts/build.sh"
fi

xattr -d com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true

echo "🚀 Launching MyCluely..."
open "$APP_DIR"

echo "✨ MyCluely is running!"
echo "   - Use the main window from the Dock or app switcher."
echo "   - Sign in, save your API key, and choose Start."
echo "   - Show HUD opens the optional compact interface."
echo "   - Shortcuts:"
echo "       • Cmd + Shift + P: Start / Pause / Resume Listening"
echo "       • Cmd + Shift + H: Show / Hide Floating HUD"
echo "       • Cmd + M: Minimize Window"
echo "       • Cmd + ,: Open Settings"
echo "       • Cmd + 1: Show Main Window"
echo "   - Closing the main window stops audio. Reopening does not start audio."
