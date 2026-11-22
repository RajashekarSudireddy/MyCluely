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
# Native controls need a desktop session. Run them explicitly when that driver
# is available; the user approved manual native checks for this migration.
if [ "${MYCLUELY_RUN_NATIVE_WINDOW_TESTS:-0}" = "1" ]; then
    ./Scripts/test_windows.sh
fi
