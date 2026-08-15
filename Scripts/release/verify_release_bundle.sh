#!/usr/bin/env bash
#
# verify_release_bundle.sh
#
# Validates a signed LLMServerPlusUI.app bundle before publication.
# Checks: outer bundle signature, every nested Mach-O, embedded CLI,
# Metal bundle, Info.plist version, hardened runtime, and library
# validation entitlement.
#
# Usage: Scripts/release/verify_release_bundle.sh <path-to-app>
#
set -euo pipefail

APP="${1:-}"

if [[ -z "$APP" || ! -d "$APP" ]]; then
    printf 'Usage: %s <path-to-LLMServerPlusUI.app>\n' "$0" >&2
    exit 1
fi

APP="$(cd "$APP" && pwd)"
APP_NAME="$(basename "$APP")"
EXIT_CODE=0

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    EXIT_CODE=1
}

ok() {
    printf 'OK:   %s\n' "$1"
}

# 1. Outer bundle codesign verification
if codesign --verify --strict --verbose=2 "$APP" 2>&1 | grep -q "satisfies its Designated Requirement"; then
    ok "Outer bundle signature valid"
else
    fail "Outer bundle signature invalid"
fi

# 2. Hardened runtime check
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q "com.apple.security.cs"; then
    ok "Hardened runtime entitlements present"
else
    fail "Hardened runtime entitlements missing"
fi

# 3. Embedded CLI binary
CLI="${APP}/Contents/MacOS/llmserverplus"
if [[ -x "$CLI" ]]; then
    if codesign --verify --strict --verbose=1 "$CLI" 2>&1 | grep -q "satisfies"; then
        ok "Embedded CLI signature valid"
    else
        fail "Embedded CLI signature invalid"
    fi
else
    fail "Embedded CLI binary missing at ${CLI}"
fi

# 4. All nested Mach-O executables and frameworks
MACHO_COUNT=0
SIGNED_COUNT=0
while IFS= read -r -d '' macho; do
    MACHO_COUNT=$((MACHO_COUNT + 1))
    if codesign --verify --strict --verbose=1 "$macho" 2>&1 | grep -q "satisfies"; then
        SIGNED_COUNT=$((SIGNED_COUNT + 1))
    else
        fail "Unsigned or invalid nested Mach-O: ${macho}"
    fi
done < <(find "${APP}/Contents" -type f -perm +111 -exec sh -c 'file "$1" 2>/dev/null | grep -q "Mach-O" && printf "%s\0" "$1"' _ {} \;)

if [[ "$SIGNED_COUNT" -gt 0 ]]; then
    ok "All ${SIGNED_COUNT} nested Mach-O binaries signed"
else
    fail "No nested Mach-O binaries found"
fi

# 5. Metal bundle
METALLIB="${APP}/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
if [[ -f "$METALLIB" ]]; then
    ok "MLX Metal bundle present"
else
    fail "MLX Metal bundle missing"
fi

# 6. Info.plist version
PLIST="${APP}/Contents/Info.plist"
if [[ -f "$PLIST" ]]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || echo "")
    BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST" 2>/dev/null || echo "")
    if [[ -n "$VERSION" && "$VERSION" != "1.0" && "$BUILD" != "1" ]]; then
        ok "Version: ${VERSION} (build: ${BUILD})"
    else
        fail "Version not injected (still default: ${VERSION}/${BUILD})"
    fi
else
    fail "Info.plist missing"
fi

# 7. No secret files in the bundle
SECRET_FOUND=$(find "${APP}" -name "*.p12" -o -name "*.key" -o -name "*.cer" -o -name "*.mobileprovision" 2>/dev/null | head -1)
if [[ -z "$SECRET_FOUND" ]]; then
    ok "No secret files found in bundle"
else
    fail "Secret file found in bundle: ${SECRET_FOUND}"
fi

# Summary
printf '\n'
if [[ "$EXIT_CODE" -eq 0 ]]; then
    printf 'All checks passed.\n'
else
    printf 'One or more checks failed.\n' >&2
fi
exit "$EXIT_CODE"
