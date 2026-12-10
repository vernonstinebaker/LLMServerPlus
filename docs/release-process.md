# LLMServerPlus Release Process

## Overview

The release pipeline produces a signed, notarized DMG containing
`LLMServerPlusUI.app` with the embedded `llmserverplus` CLI binary.

## Prerequisites

1. **Apple Developer ID Application certificate** in your keychain.
2. **App-specific password** for notarization (create at
   appleid.apple.com → Sign-In and Security → App-Specific Passwords).
3. **Signing values**: the committed project carries placeholder signing
   values (`TEAMID`), so `Scripts/release/build_release.sh` applies the real
   identity itself. Put it in the gitignored
   `Xcode/ReleaseSigning.local.xcconfig` (copy `Xcode/ReleaseSigning.xcconfig`
   and replace the placeholders), or export the two variables; the
   environment wins over the file.

   ```
   CODE_SIGN_IDENTITY = Developer ID Application: Your Name (TEAMID)
   DEVELOPMENT_TEAM = TEAMID
   ```

   `Scripts/release/signing_env.sh` reads the two keys as text. Never
   `source` the xcconfig: the unquoted parentheses in an identity name leave
   the variable empty, and `xcodebuild` then fails with "An empty code signing
   identity is not valid".

4. **Environment variables** for notarization:

   ```bash
   export NOTARIZATION_APPLE_ID="your@email.com"
   export NOTARIZATION_TEAM_ID="TEAMID"
   export NOTARIZATION_PASSWORD="xxxx-xxxx-xxxx-xxxx"
   ```

   Alternatively, store credentials in keychain and set
   `NOTARIZATION_KEYCHAIN_PROFILE` instead of the password.

## Building a Release

```bash
# Full release with notarization
Scripts/release/build_release.sh

# Skip notarization (for local testing of signing only)
Scripts/release/build_release.sh --skip-notarize

# Custom output directory
Scripts/release/build_release.sh --output-dir /tmp/release
```

The script:
1. Verifies the git tree is clean and resolves the signing identity and team.
2. Builds a Release archive via `xcodebuild archive`, passing
   `CODE_SIGN_IDENTITY`, `DEVELOPMENT_TEAM`, and `CODE_SIGN_STYLE=Manual` as
   build-setting overrides (SwiftPM package targets default to automatic
   signing and reject a manually specified identity otherwise).
3. Runs `verify_release_bundle.sh` on the built app.
4. Creates a DMG with the app and a symlink to /Applications.
5. Signs the DMG.
6. Submits to notarization via `notarytool` and waits.
7. Staples the notarization ticket.
8. Runs `spctl assess` on the final DMG.

## Verifying a Release Bundle

```bash
Scripts/release/verify_release_bundle.sh /path/to/LLMServerPlusUI.app
```

Checks:
- Outer bundle signature
- Embedded CLI signature
- All nested Mach-O signatures
- MLX Metal bundle presence
- Info.plist version injection
- Hardened runtime entitlements
- No secret files in the bundle

## Version Checking

```bash
# Check git tree and tag only
Scripts/release/check_version.sh

# Also check a built app's Info.plist
Scripts/release/check_version.sh /path/to/LLMServerPlusUI.app
```

## Install

1. Mount the DMG.
2. Drag `LLMServerPlusUI.app` to `/Applications/`.
3. Launch the app. macOS Gatekeeper will verify the notarization ticket.
4. The menu bar app starts the embedded server automatically (after onboarding).

## Upgrade

1. Stop the running server (menu bar → Stop Server, or
   `curl -X POST http://127.0.0.1:5801/v1/shutdown`).
2. Replace `/Applications/LLMServerPlusUI.app` with the new version.
3. Launch the new app. Configuration in `~/.llmserverplus/` is preserved.

## Rollback

1. Keep the previous DMG (or the previous `.app` backup).
2. Stop the running server.
3. Replace `/Applications/LLMServerPlusUI.app` with the prior version.
4. Launch the old app.

A rollback is always a prior signed release, not an ad-hoc bundle copy.
Keep at least the most recent DMG for rollback purposes.

## CLI Release Artifact

The standalone `llmserverplus` CLI binary is a separate distribution
artifact from the UI app. The UI app bundles its own copy at
`Contents/MacOS/llmserverplus`; this copy is not updated independently
of the UI app.

For headless/server use without the UI:
- Build the CLI via `swift build -c release` or
  `Scripts/xcode-mlx.sh build --release`.
- Copy the binary from `.build/release/llmserverplus` (SwiftPM) or
  the Xcode build products directory.
- The standalone CLI is not notarized or signed by the release
  pipeline. It is intended for local/headless use only.
- A Homebrew formula or signed CLI archive is a future task and
  is not part of the current release pipeline.

## File Layout

```
Scripts/release/
  build_release.sh         # Full build + sign + DMG + notarize + staple
  signing_env.sh           # Resolve signing identity/team: environment, else local xcconfig
  verify_release_bundle.sh  # Validate signed bundle structure
  check_version.sh          # Git commit date/commit vs plist agreement

Run `check_version.sh <app>` against a freshly archived app before making new
commits: it compares the plist with `HEAD`, so it fails once `HEAD` moves past
the commit the bundle was built from.

Xcode/
  ReleaseSigning.xcconfig          # Template (committed, placeholder values)
  ReleaseSigning.local.xcconfig    # Local copy (gitignored, real values)
  LLMServerPlus.entitlements       # Hardened runtime + network + library validation

docs/
  release-process.md              # This document
  library-validation-audit.md      # Entitlement audit and removal plan
```
