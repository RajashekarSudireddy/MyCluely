#!/bin/bash
# Read-only status inspection. Never print identities, hashes, keys, or responses.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"
mkdir -p .tmp
WORK_DIR=$(mktemp -d "$DIR/.tmp/auth-status.XXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "$WORK_DIR/main.swift" <<'SWIFT'
import Foundation

@main
private struct AuthStatusInspector {
    static func main() {
        let defaults = UserDefaults(suiteName: "com.mycluely.MyCluely")!
        let legacyKeys = [
            "mycluely_registered_accounts_v1",
            "mycluely_active_session_email_v1",
            "mycluely_gemini_api_key",
            "audiohud_gemini_api_key",
            "mycluely_openai_api_key"
        ]
        let count = legacyKeys.filter { defaults.object(forKey: $0) != nil }.count
        print("Legacy sensitive preference fields present: \(count)")

        let sessionKeys = [
            "com.mycluely.local_session.active_user_email",
            "com.mycluely.local_session.firebase_auth_session_v1"
        ]
        let sessionPresent = sessionKeys.filter { defaults.object(forKey: $0) != nil }.count
        print("Encrypted local session records present: \(sessionPresent)")

        let migratedLegacyPrefix = "com.mycluely.local_session.legacy_"
        let knownMigratedLegacyKeys: Set<String> = [
            "com.mycluely.local_session.legacy_mycluely_gemini_api_key",
            "com.mycluely.local_session.legacy_audiohud_gemini_api_key",
            "com.mycluely.local_session.legacy_mycluely_openai_api_key"
        ]
        let domainKeys = Set(defaults.persistentDomain(forName: "com.mycluely.MyCluely")?.keys.map { $0 } ?? [])
        let migratedLegacyRemaining = domainKeys
            .filter { $0.hasPrefix(migratedLegacyPrefix) }
            .union(knownMigratedLegacyKeys.filter { defaults.object(forKey: $0) != nil })
        print("Encrypted migrated legacy keys present (com.mycluely.local_session.legacy_*): \(migratedLegacyRemaining.count)")
    }
}
SWIFT

swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
    -module-cache-path "$WORK_DIR/cache" "$WORK_DIR/main.swift" -o "$WORK_DIR/inspect"
"$WORK_DIR/inspect"

if [ -f "Resources/GoogleService-Info.plist" ]; then
    echo "Firebase client config: present (Resources/GoogleService-Info.plist)"
else
    echo "Firebase client config: absent"
fi

if [ -f "firebase.json" ]; then
    echo "Firebase project config: present (firebase.json)"
else
    echo "Firebase project config: absent"
fi

APP_BINARY="$DIR/build/MyCluely.app/Contents/MacOS/MyCluely"
if [ -f "$APP_BINARY" ]; then
    if otool -L "$APP_BINARY" | grep -q "Security.framework"; then
        echo "FAIL: $APP_BINARY still links Security.framework" >&2
        exit 1
    fi
    if nm -u "$APP_BINARY" 2>/dev/null | grep -Eiq "SecItem|SecKeychain"; then
        echo "FAIL: $APP_BINARY still references Keychain SecItem symbols" >&2
        exit 1
    fi
    echo "Binary Keychain audit: PASS (zero Security.framework linkage or SecItem references)"
fi
