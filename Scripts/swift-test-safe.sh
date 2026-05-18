#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUNDLE_PATH="$ROOT_DIR/.build/arm64-apple-macosx/debug/LLMServerPlusPackageTests.xctest/Contents/MacOS/LLMServerPlusPackageTests"
LOCK_DIR="$ROOT_DIR/.swift-test-lock"
LOCK_PID_FILE="$LOCK_DIR/pid"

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

swift test "$@"
