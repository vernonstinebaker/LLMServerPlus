#!/usr/bin/env bash
#
# build_release.sh
#
# Builds, signs, archives, creates a DMG, notarizes, and staples
# LLMServerPlusUI.app. Each step fails closed on missing credentials
# or unsigned nested code.
#
# Prerequisites:
#   - Apple Developer ID Application certificate in keychain
#   - CODE_SIGN_IDENTITY and DEVELOPMENT_TEAM in the environment, or in the
#     gitignored Xcode/ReleaseSigning.local.xcconfig (see signing_env.sh).
#     The committed project carries placeholder signing values, so both are
#     passed to `xcodebuild archive` as build-setting overrides, together
#     with CODE_SIGN_STYLE=Manual (package targets use automatic signing and
#     reject a manually specified identity otherwise).
#   - For notarization (optional, skip with --skip-notarize):
#     Preferred: NOTARIZATION_KEY_PATH, NOTARIZATION_KEY_ID, NOTARIZATION_ISSUER
#       (App Store Connect API key; works in headless/SSH/agent sessions)
#     Fallback:  NOTARIZATION_KEYCHAIN_PROFILE
#     Legacy:    NOTARIZATION_APPLE_ID, NOTARIZATION_TEAM_ID, NOTARIZATION_PASSWORD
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

# The committed project carries placeholder signing values; the real identity
# comes from the environment or the gitignored local xcconfig.
. "$ROOT/Scripts/release/signing_env.sh" "$ROOT/Xcode/ReleaseSigning.local.xcconfig"

require_env CODE_SIGN_IDENTITY
require_env DEVELOPMENT_TEAM

NOTARY_AUTH_ARGS=()
if [[ "$SKIP_NOTARIZE" == "false" ]]; then
    if [[ -n "${NOTARIZATION_KEY_PATH:-}" && -n "${NOTARIZATION_KEY_ID:-}" && -n "${NOTARIZATION_ISSUER:-}" ]]; then
        if [[ ! -r "$NOTARIZATION_KEY_PATH" ]]; then
            printf 'Notarization API key file is not readable: %s\n' "$NOTARIZATION_KEY_PATH" >&2
            exit 1
        fi
        NOTARY_AUTH_ARGS=(
            --key "$NOTARIZATION_KEY_PATH"
            --key-id "$NOTARIZATION_KEY_ID"
            --issuer "$NOTARIZATION_ISSUER"
        )
    elif [[ -n "${NOTARIZATION_KEYCHAIN_PROFILE:-}" ]]; then
        NOTARY_AUTH_ARGS=(--keychain-profile "$NOTARIZATION_KEYCHAIN_PROFILE")
    elif [[ -n "${NOTARIZATION_APPLE_ID:-}" && -n "${NOTARIZATION_TEAM_ID:-}" && -n "${NOTARIZATION_PASSWORD:-}" ]]; then
        NOTARY_AUTH_ARGS=(
            --apple-id "$NOTARIZATION_APPLE_ID"
            --team-id "$NOTARIZATION_TEAM_ID"
            --password "$NOTARIZATION_PASSWORD"
        )
    else
        printf 'Missing notarization credentials: set NOTARIZATION_KEY_PATH/NOTARIZATION_KEY_ID/NOTARIZATION_ISSUER, NOTARIZATION_KEYCHAIN_PROFILE, or NOTARIZATION_APPLE_ID/NOTARIZATION_TEAM_ID/NOTARIZATION_PASSWORD\n' >&2
        exit 1
    fi
fi

# Verify git is clean for release
DIRTY=$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)
if [[ -n "$DIRTY" ]]; then
    printf 'Working tree is dirty. Commit or stash changes before building a release.\n' >&2
    exit 1
fi

VERSION=$(git -C "$ROOT" log -1 --format=%cs 2>/dev/null || date -u +%Y-%m-%d)
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")
printf 'Building date version %s (commit %s)\n' "$VERSION" "$COMMIT"

if [[ ! -d "$PROJECT_PATH" ]]; then
    printf 'Missing %s — the Xcode project is committed to the repo.\n' "$PROJECT_PATH" >&2
    exit 1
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
    "CODE_SIGN_STYLE=Manual" \
    "CODE_SIGN_IDENTITY=${CODE_SIGN_IDENTITY}" \
    "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}" \
    "OTHER_CODE_SIGN_FLAGS=--timestamp" \
    archive

APP_PATH="$ARCHIVE_PATH/Products/Applications/LLMServerPlusUI.app"
if [[ ! -d "$APP_PATH" ]]; then
    printf 'Archive did not produce LLMServerPlusUI.app at %s\n' "$ARCHIVE_PATH" >&2
    exit 1
fi

# Enforce the date-version stamp on the archive product. The Inject Git
# Version phase stamps during the build, but ProcessInfoPlistFile can
# regenerate the archive's Info.plist from Xcode/Info.plist afterwards
# (observed 2026-12-20: the shipped plist carried raw MARKETING_VERSION /
# CURRENT_PROJECT_VERSION). The bundle is re-signed below regardless, so
# stamping here keeps the CodeSign seal valid.
PLIST="${APP_PATH}/Contents/Info.plist"
CUR_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || echo "")
CUR_COMMIT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST" 2>/dev/null || echo "")
if [[ "$CUR_VERSION" != "$VERSION" ]]; then
    printf 'Stamping CFBundleShortVersionString %s (archive carried %s)\n' "$VERSION" "${CUR_VERSION:-<none>}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
fi
if [[ "$CUR_COMMIT" != "$COMMIT" ]]; then
    printf 'Stamping CFBundleVersion %s (archive carried %s)\n' "$COMMIT" "${CUR_COMMIT:-<none>}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $COMMIT" "$PLIST"
fi

printf '\n=== Re-signing bundle for notarization ===\n'
codesign --force --options runtime --timestamp \
    --sign "$CODE_SIGN_IDENTITY" \
    "$APP_PATH/Contents/MacOS/llmserverplus"
codesign --force --options runtime --timestamp \
    --entitlements "$ROOT/Xcode/LLMServerPlus.entitlements" \
    --sign "$CODE_SIGN_IDENTITY" \
    "$APP_PATH"

# Verify the built bundle
printf '\n=== Verifying bundle ===\n'
"$ROOT/Scripts/release/verify_release_bundle.sh" "$APP_PATH"

# Notarize the app BEFORE staging the DMG. Notarizing the DMG alone leaves
# the enclosed app without its staple attached (observed 2026-12-20), so
# the canonical order is: notarize + staple the app, then build and
# notarize the DMG from the stapled app.
if [[ "$SKIP_NOTARIZE" == "true" ]]; then
    printf '\nSkipping notarization (--skip-notarize)\n'
else
    printf '\n=== Notarizing app ===\n'
    APP_ZIP="$OUTPUT_DIR/LLMServerPlusUI-${VERSION}.app.zip"
    ditto -c -k --keepParent "$APP_PATH" "$APP_ZIP"
    xcrun notarytool submit "$APP_ZIP" \
        "${NOTARY_AUTH_ARGS[@]}" \
        --wait
    rm -f "$APP_ZIP"
    xcrun stapler staple "$APP_PATH"
    xcrun stapler validate "$APP_PATH"
fi

# Create DMG
printf '\n=== Creating DMG ===\n'
DMG_NAME="LLMServerPlusUI-${VERSION}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
STAGING_DIR=$(mktemp -d)
trap 'rm -rf "$STAGING_DIR"' EXIT

ditto "$APP_PATH" "$STAGING_DIR/LLMServerPlusUI.app"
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

if [[ "$SKIP_NOTARIZE" == "true" ]]; then
    printf '\nDMG not stapled (notarization skipped)\n'
else
    printf '\n=== Notarizing DMG ===\n'
    xcrun notarytool submit "$DMG_PATH" \
        "${NOTARY_AUTH_ARGS[@]}" \
        --wait

    # Staple
    printf '\n=== Stapling ticket ===\n'
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    printf 'Notarization tickets stapled and validated\n'
fi

# Final verification
printf '\n=== Final verification ===\n'
if [[ "$SKIP_NOTARIZE" == "false" ]]; then
    spctl --assess --type open --context context:primary-signature -v "$DMG_PATH" 2>&1
    spctl --assess --type exec -vv "$APP_PATH" 2>&1
else
    spctl --assess --type open --context context:primary-signature -v "$DMG_PATH" 2>&1 || true
    spctl --assess --type exec -vv "$APP_PATH" 2>&1 || true
fi

printf '\nRelease artifacts:\n'
printf '  DMG:  %s\n' "$DMG_PATH"
printf '  App:  %s\n' "$APP_PATH"
printf '\nDone.\n'
