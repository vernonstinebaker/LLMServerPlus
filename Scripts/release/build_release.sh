#!/usr/bin/env bash
#
# build_release.sh
#
# Builds, signs, archives, creates a DMG, notarizes, and staples
# LLMServerPlusUI.app. Each step fails closed on missing credentials
# or unsigned nested code.
#
# Prerequisites:
#   - xcodegen installed (brew install xcodegen)
#   - Apple Developer ID Application certificate in keychain
#   - Environment variables (or ReleaseSigning.local.xcconfig):
#     CODE_SIGN_IDENTITY, DEVELOPMENT_TEAM
#   - For notarization (optional, skip with --skip-notarize):
#     NOTARIZATION_APPLE_ID, NOTARIZATION_TEAM_ID,
#     NOTARIZATION_PASSWORD (or NOTARIZATION_KEYCHAIN_PROFILE)
#
# Usage:
#   Scripts/release/build_release.sh [--skip-notarize] [--output-dir <dir>]
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT_PATH="$ROOT/LLMServerPlus.xcodeproj"
SCHEME="LLMServerPlusUI"
CONFIGURATION="Release"
DERIVED_DATA="$ROOT/.build-xcode"
OUTPUT_DIR="${ROOT}/.build-release"
SKIP_NOTARIZE=false

# Parse args
while [[ $# -gt 0 ]]; do
    case "$1" in
        --skip-notarize) SKIP_NOTARIZE=true; shift ;;
        --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
        *) printf 'Unknown argument: %s\n' "$1" >&2; exit 1 ;;
    esac
done

# Check prerequisites
require_env() {
    local name="$1"
    if [[ -z "${!name:-}" ]]; then
        printf 'Missing required environment variable: %s\n' "$name" >&2
        exit 1
    fi
}

require_env CODE_SIGN_IDENTITY
require_env DEVELOPMENT_TEAM

if [[ "$SKIP_NOTARIZE" == "false" ]]; then
    require_env NOTARIZATION_APPLE_ID
    require_env NOTARIZATION_TEAM_ID
    if [[ -z "${NOTARIZATION_PASSWORD:-}" && -z "${NOTARIZATION_KEYCHAIN_PROFILE:-}" ]]; then
        printf 'Missing notarization credentials: set NOTARIZATION_PASSWORD or NOTARIZATION_KEYCHAIN_PROFILE\n' >&2
        exit 1
    fi
fi

# Verify git is clean for release
DIRTY=$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)
if [[ -n "$DIRTY" ]]; then
    printf 'Working tree is dirty. Commit or stash changes before building a release.\n' >&2
    exit 1
fi

TAG=$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo "0.0.0")
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")
printf 'Building release %s (commit %s)\n' "$TAG" "$COMMIT"

# Ensure project is generated
if [[ ! -d "$PROJECT_PATH" ]]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
        printf 'xcodegen is not installed. Run: brew install xcodegen\n' >&2
        exit 1
    fi
    (cd "$ROOT" && xcodegen generate >/dev/null)
fi

# Build archive
printf '\n=== Building archive ===\n'
ARCHIVE_PATH="$OUTPUT_DIR/LLMServerPlusUI.xcarchive"
xcodebuild \
    -project "$PROJECT_PATH" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$DERIVED_DATA" \
    -archivePath "$ARCHIVE_PATH" \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    ARCHS=arm64 \
    archive

APP_PATH="$ARCHIVE_PATH/Products/Applications/LLMServerPlusUI.app"
if [[ ! -d "$APP_PATH" ]]; then
    printf 'Archive did not produce LLMServerPlusUI.app at %s\n' "$ARCHIVE_PATH" >&2
    exit 1
fi

# Verify the built bundle
printf '\n=== Verifying bundle ===\n'
"$ROOT/Scripts/release/verify_release_bundle.sh" "$APP_PATH"

# Create DMG
printf '\n=== Creating DMG ===\n'
DMG_NAME="LLMServerPlusUI-${TAG}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
STAGING_DIR=$(mktemp -d)
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_PATH" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
    -volname "LLMServerPlusUI" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

printf 'DMG created: %s\n' "$DMG_PATH"

# Sign the DMG
printf '\n=== Signing DMG ===\n'
codesign --force --sign "$CODE_SIGN_IDENTITY" --timestamp "$DMG_PATH"

# Notarize
if [[ "$SKIP_NOTARIZE" == "true" ]]; then
    printf '\nSkipping notarization (--skip-notarize)\n'
else
    printf '\n=== Notarizing DMG ===\n'
    if [[ -n "${NOTARIZATION_KEYCHAIN_PROFILE:-}" ]]; then
        xcrun notarytool submit "$DMG_PATH" \
            --keychain-profile "$NOTARIZATION_KEYCHAIN_PROFILE" \
            --wait
    else
        xcrun notarytool submit "$DMG_PATH" \
            --apple-id "$NOTARIZATION_APPLE_ID" \
            --team-id "$NOTARIZATION_TEAM_ID" \
            --password "$NOTARIZATION_PASSWORD" \
            --wait
    fi

    # Staple
    printf '\n=== Stapling ticket ===\n'
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    ok "Notarization ticket stapled and validated"
fi

# Final verification
printf '\n=== Final verification ===\n'
spctl assess -v "$DMG_PATH" 2>&1 || true

printf '\nRelease artifacts:\n'
printf '  DMG:  %s\n' "$DMG_PATH"
printf '  App:  %s\n' "$APP_PATH"
printf '\nDone.\n'
