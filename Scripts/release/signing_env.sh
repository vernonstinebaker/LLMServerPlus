#!/usr/bin/env bash
#
# signing_env.sh
#
# Resolves CODE_SIGN_IDENTITY, DEVELOPMENT_TEAM, and notarization variables
# for a release build. The committed project carries placeholder signing
# values, so real values come from the environment, else from the gitignored
# Xcode/ReleaseSigning.local.xcconfig passed as the first argument, else from
# the machine-wide ~/Config/Local.xcconfig (using RELEASE_CODE_SIGN_IDENTITY,
# DEVELOPMENT_TEAM, NOTARIZATION_KEY_PATH/NOTARIZATION_KEY_ID/NOTARIZATION_ISSUER,
# and NOTARIZATION_KEYCHAIN_PROFILE). Source this file;
# xcconfig files are read as text and never evaluated as shell.
#
# Usage:
#   . Scripts/release/signing_env.sh Xcode/ReleaseSigning.local.xcconfig
#

signing_xcconfig_value() {
    sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" \
        | head -n 1 \
        | sed -E -e 's/^"//' -e 's/"$//' -e 's/[[:space:]]+$//' || true
}

_apply_signing_xcconfig() {
    local cfg="$1"
    [[ -n "$cfg" && -r "$cfg" ]] || return 0
    CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-$(signing_xcconfig_value CODE_SIGN_IDENTITY "$cfg")}"
    CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-$(signing_xcconfig_value RELEASE_CODE_SIGN_IDENTITY "$cfg")}"
    DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(signing_xcconfig_value DEVELOPMENT_TEAM "$cfg")}"
    NOTARIZATION_KEY_PATH="${NOTARIZATION_KEY_PATH:-$(signing_xcconfig_value NOTARIZATION_KEY_PATH "$cfg")}"
    NOTARIZATION_KEY_ID="${NOTARIZATION_KEY_ID:-$(signing_xcconfig_value NOTARIZATION_KEY_ID "$cfg")}"
    NOTARIZATION_ISSUER="${NOTARIZATION_ISSUER:-$(signing_xcconfig_value NOTARIZATION_ISSUER "$cfg")}"
    NOTARIZATION_KEYCHAIN_PROFILE="${NOTARIZATION_KEYCHAIN_PROFILE:-$(signing_xcconfig_value NOTARIZATION_KEYCHAIN_PROFILE "$cfg")}"
    NOTARIZATION_APPLE_ID="${NOTARIZATION_APPLE_ID:-$(signing_xcconfig_value NOTARIZATION_APPLE_ID "$cfg")}"
    NOTARIZATION_TEAM_ID="${NOTARIZATION_TEAM_ID:-$(signing_xcconfig_value NOTARIZATION_TEAM_ID "$cfg")}"
}

_apply_signing_xcconfig "${1:-}"
_apply_signing_xcconfig "${HOME}/Config/Local.xcconfig"

unset -f signing_xcconfig_value _apply_signing_xcconfig
