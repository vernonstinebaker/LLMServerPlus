#!/usr/bin/env bash
#
# signing_env.sh
#
# Resolves CODE_SIGN_IDENTITY and DEVELOPMENT_TEAM for a release build. The
# committed project carries placeholder signing values, so the real identity
# comes from the environment, or else from the gitignored
# Xcode/ReleaseSigning.local.xcconfig passed as the first argument. Source
# this file; the xcconfig is read as text and never evaluated as shell.
#
# Usage:
#   . Scripts/release/signing_env.sh Xcode/ReleaseSigning.local.xcconfig
#

signing_xcconfig_value() {
    sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" \
        | head -n 1 \
        | sed -E -e 's/^"//' -e 's/"$//' -e 's/[[:space:]]+$//' || true
}

if [[ -n "${1:-}" && -r "$1" ]]; then
    CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-$(signing_xcconfig_value CODE_SIGN_IDENTITY "$1")}"
    DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(signing_xcconfig_value DEVELOPMENT_TEAM "$1")}"
fi

unset -f signing_xcconfig_value
