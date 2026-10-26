#!/usr/bin/env bash
#
# check_version.sh
#
# Verifies that the commit date, commit, and Info.plist version agree.
# Fails if the tree is dirty, git metadata is missing, or the
# plist version doesn't match the commit date.
#
# Usage: Scripts/release/check_version.sh [<path-to-app>]
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Check for dirty tree
DIRTY=$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)
if [[ -n "$DIRTY" ]]; then
    printf 'FAIL: Working tree is dirty\n' >&2
    git -C "$ROOT" status --short >&2
    exit 1
fi
printf 'OK:   Working tree is clean\n'

# Date version from the commit date and short commit
VERSION=$(git -C "$ROOT" log -1 --format=%cs 2>/dev/null || echo "")
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo "")

if [[ -z "$VERSION" ]]; then
    printf 'FAIL: No commit date found\n' >&2
    exit 1
fi
printf 'OK:   Date version: %s\n' "$VERSION"
printf 'OK:   Git commit: %s\n' "$COMMIT"

# If a path to an app bundle is provided, check Info.plist
APP="${1:-}"
if [[ -n "$APP" && -d "$APP" ]]; then
    PLIST="${APP}/Contents/Info.plist"
    if [[ ! -f "$PLIST" ]]; then
        printf 'FAIL: Info.plist not found at %s\n' "$PLIST" >&2
        exit 1
    fi

    PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || echo "")
    PLIST_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST" 2>/dev/null || echo "")

    if [[ "$PLIST_VERSION" != "$VERSION" ]]; then
        printf 'FAIL: Plist version (%s) does not match commit date (%s)\n' "$PLIST_VERSION" "$VERSION" >&2
        exit 1
    fi
    printf 'OK:   Plist version matches commit date: %s\n' "$PLIST_VERSION"

    if [[ "$PLIST_BUILD" != "$COMMIT" ]]; then
        printf 'FAIL: Plist build (%s) does not match commit (%s)\n' "$PLIST_BUILD" "$COMMIT" >&2
        exit 1
    fi
    printf 'OK:   Plist build matches commit: %s\n' "$PLIST_BUILD"

    # Verify plist files in the repo are not mutated by the build
    REPO_PLIST="$ROOT/Xcode/Info.plist"
    REPO_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$REPO_PLIST" 2>/dev/null || echo "")
    if [[ "$REPO_VERSION" == "1.0" ]]; then
        printf 'OK:   Repo Info.plist preserved (default version 1.0)\n'
    else
        printf 'WARN:  Repo Info.plist version is %s (expected 1.0)\n' "$REPO_VERSION" >&2
    fi
fi

printf '\nAll version checks passed.\n'
