#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUNDLE_PATH="$ROOT_DIR/.build/arm64-apple-macosx/debug/LLMServerPlusPackageTests.xctest/Contents/MacOS/LLMServerPlusPackageTests"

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

trap cleanup_orphaned_helpers EXIT INT TERM

cleanup_orphaned_helpers

swift test "$@"
