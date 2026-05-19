#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SWIFTPM_CONFIGURATION="${LLMSERVERPLUS_SWIFTPM_CONFIGURATION:-debug}"
XCODE_DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
SWIFTPM_TESTING_HELPER="$XCODE_DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
SWIFT_RUNTIME_DIR="$XCODE_DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx"
TEST_FRAMEWORK_PATHS="$XCODE_DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks:$XCODE_DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/PrivateFrameworks:$SWIFT_RUNTIME_DIR"
TEST_LIBRARY_PATHS="$XCODE_DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/usr/lib:$SWIFT_RUNTIME_DIR"
LOCK_DIR="$ROOT_DIR/.swift-test-lock"
LOCK_PID_FILE="$LOCK_DIR/pid"

test_bundle_path() {
    local candidates=(
        "$ROOT_DIR/.build/arm64-apple-macosx/$SWIFTPM_CONFIGURATION/LLMServerPlusPackageTests.xctest/Contents/MacOS/LLMServerPlusPackageTests"
        "$ROOT_DIR/.build/$SWIFTPM_CONFIGURATION/LLMServerPlusPackageTests.xctest/Contents/MacOS/LLMServerPlusPackageTests"
    )

    local candidate
    for candidate in "${candidates[@]}"; do
        if [[ -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return
        fi
    done

    printf '%s\n' "${candidates[0]}"
}

TEST_BUNDLE_PATH="$(test_bundle_path)"

cleanup_lock() {
    if [[ ! -d "$LOCK_DIR" ]]; then
        return
    fi

    lock_pid="$(tr -d '[:space:]' < "$LOCK_PID_FILE" 2>/dev/null || true)"
    if [[ "$lock_pid" == "$$" ]]; then
        rm -f "$LOCK_PID_FILE"
        rmdir "$LOCK_DIR" 2>/dev/null || true
    fi
}

acquire_lock() {
    if mkdir "$LOCK_DIR" 2>/dev/null; then
        printf '%s\n' "$$" > "$LOCK_PID_FILE"
        return
    fi

    lock_pid="$(tr -d '[:space:]' < "$LOCK_PID_FILE" 2>/dev/null || true)"
    if [[ -n "$lock_pid" ]] && kill -0 "$lock_pid" 2>/dev/null; then
        printf 'Refusing to start overlapping swift test in %s (active pid %s).\n' "$ROOT_DIR" "$lock_pid" >&2
        exit 1
    fi

    rm -f "$LOCK_PID_FILE"
    rmdir "$LOCK_DIR" 2>/dev/null || true

    if mkdir "$LOCK_DIR" 2>/dev/null; then
        printf '%s\n' "$$" > "$LOCK_PID_FILE"
        return
    fi

    printf 'Refusing to start overlapping swift test in %s.\n' "$ROOT_DIR" >&2
    exit 1
}

cleanup_orphaned_helpers() {
    helper_pids="$(pgrep -f "swiftpm-testing-helper.*$TEST_BUNDLE_PATH" || true)"

    for pid in $helper_pids; do
        [[ -z "$pid" ]] && continue

        ppid="$(ps -p "$pid" -o ppid= | tr -d ' ' || true)"
        if [[ "$ppid" == "1" ]]; then
            kill "$pid" 2>/dev/null || true
        fi
    done
}

trap 'cleanup_orphaned_helpers; cleanup_lock' EXIT INT TERM

cleanup_orphaned_helpers
acquire_lock

use_direct_helper=false
for arg in "$@"; do
    if [[ "$arg" == "--skip-build" ]]; then
        use_direct_helper=true
        break
    fi
done

if [[ "$use_direct_helper" == true && -x "$SWIFTPM_TESTING_HELPER" && -x "$TEST_BUNDLE_PATH" ]]; then
    DYLD_FRAMEWORK_PATH="$TEST_FRAMEWORK_PATHS" \
    DYLD_LIBRARY_PATH="$TEST_LIBRARY_PATHS" \
    "$SWIFTPM_TESTING_HELPER" \
        --test-bundle-path "$TEST_BUNDLE_PATH" \
        "$@" \
        "$TEST_BUNDLE_PATH" \
        --testing-library swift-testing
else
    swift test "$@"
fi
