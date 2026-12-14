#!/bin/bash
# No real Keychain access, microphone capture, or paid provider calls.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"
mkdir -p .tmp
TEST_DIR=$(mktemp -d "$DIR/.tmp/security-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
SWIFT_SOURCES=()
while IFS= read -r source; do
    SWIFT_SOURCES+=("$source")
done < <(find Sources -name '*.swift' ! -name Main.swift | sort)
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/AuthManagerTests.swift -o "$TEST_DIR/auth-tests"
"$TEST_DIR/auth-tests"
# Only offline payload/audio tests run unless a caller explicitly opts in.
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/OpenAILiveClientTests.swift \
    -o "$TEST_DIR/openai-tests"
env -u MYCLUELY_RUN_LIVE_TESTS -u OPENAI_API_KEY "$TEST_DIR/openai-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library -module-cache-path "$TEST_DIR/cache" \
    Sources/Speech/QuestionDetector.swift Tests/QuestionDetectorTests.swift \
    -o "$TEST_DIR/question-tests"
"$TEST_DIR/question-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library -module-cache-path "$TEST_DIR/cache" \
    -framework AVFoundation -framework CoreMedia \
    Sources/Audio/AudioBufferConverter.swift Tests/AudioBufferConverterTests.swift \
    -o "$TEST_DIR/audio-converter-tests"
"$TEST_DIR/audio-converter-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/AudioManagerTests.swift \
    -o "$TEST_DIR/audio-manager-tests"
"$TEST_DIR/audio-manager-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library -module-cache-path "$TEST_DIR/cache" \
    Sources/AI/AsyncOperationEpoch.swift Tests/AsyncOperationEpochTests.swift \
    -o "$TEST_DIR/engine-epoch-tests"
"$TEST_DIR/engine-epoch-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library -module-cache-path "$TEST_DIR/cache" \
    Sources/Model/QAItem.swift Sources/AI/AnswerService.swift Tests/AnswerServiceLifecycleTests.swift \
    -o "$TEST_DIR/answer-lifecycle-tests"
"$TEST_DIR/answer-lifecycle-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/ListeningSessionControllerTests.swift \
    -o "$TEST_DIR/listening-session-tests"
"$TEST_DIR/listening-session-tests"
swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -Xfrontend -disable-sandbox -module-cache-path "$TEST_DIR/cache" \
    -framework AppKit -framework SwiftUI -framework ScreenCaptureKit \
    -framework Speech -framework AVFoundation -framework CoreMedia \
    -framework CryptoKit -framework AuthenticationServices \
    "${SWIFT_SOURCES[@]}" Tests/AppStatePresentationTests.swift \
    -o "$TEST_DIR/presentation-tests"
"$TEST_DIR/presentation-tests"
# Verify Scripts/security_scan.py rejects symlinked .git directories and metadata files.
SCAN_ROOT="$TEST_DIR/scan-root"
EXT_DIR="$TEST_DIR/external-targets"
mkdir -p "$SCAN_ROOT/linked-repo" "$EXT_DIR/ext-repo"
EXT_SECRET_FILE="$EXT_DIR/external-config"
printf '[core]\n\trepositoryformatversion = 0\n# %s%s\n' 'sk-proj-' '0123456789abcdef0123456789' > "$EXT_SECRET_FILE"
git init -q "$EXT_DIR/ext-repo"
printf '%s%s\n' 'sk-proj-' 'fedcba9876543210fedcba9876' | git -C "$EXT_DIR/ext-repo" hash-object -w --stdin >/dev/null
ln -s "$EXT_DIR/ext-repo/.git" "$SCAN_ROOT/linked-repo/.git"
git init -q "$SCAN_ROOT/meta-repo"
rm -f "$SCAN_ROOT/meta-repo/.git/config"
ln -s "$EXT_SECRET_FILE" "$SCAN_ROOT/meta-repo/.git/config"
mkdir -p "$SCAN_ROOT/meta-repo/.git/logs"
ln -s "$EXT_SECRET_FILE" "$SCAN_ROOT/meta-repo/.git/logs/HEAD"
SCAN_OUT="$TEST_DIR/security-scan-symlink.out"
python3 Scripts/security_scan.py --root "$SCAN_ROOT" > "$SCAN_OUT"
grep -Fq "REVIEW symlink (review target): linked-repo/.git" "$SCAN_OUT"
grep -Fq "REVIEW symlink (review target): meta-repo/.git/config" "$SCAN_OUT"
grep -Fq "REVIEW symlink (review target): meta-repo/.git/logs/HEAD" "$SCAN_OUT"
if grep -Eq "REVIEW (git-metadata-|git-provider-key|provider-key)" "$SCAN_OUT"; then
    echo "FAIL: security_scan.py followed a .git symlink into an external target" >&2
    cat "$SCAN_OUT" >&2
    exit 1
fi
echo "PASS: security_scan.py rejects symlinked .git directories and metadata files without reading external targets"
# Native controls need a desktop session. Run them explicitly when that driver
# is available; the user approved manual native checks for this migration.
if [ "${MYCLUELY_RUN_NATIVE_WINDOW_TESTS:-0}" = "1" ]; then
    ./Scripts/test_windows.sh
fi
