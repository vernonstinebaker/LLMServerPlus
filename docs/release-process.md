# LLMServerPlus Release Process

## Overview

The release pipeline produces a signed, notarized DMG containing
`LLMServerPlusUI.app` with the embedded `llmserverplus` CLI binary.

## Prerequisites

1. **Apple Developer ID Application certificate** in your keychain.
2. **Notarization credentials** — preferred: an **App Store Connect API key**
   (`.p8`, **Developer** role, saved with `chmod 600` under `~/Config/`),
   which has zero macOS Keychain dependency and works identically in GUI, SSH,
   LaunchAgent, and automated sessions. Fallback: an app-specific password
   stored in a `notarytool` keychain profile (`xcode-notarize`).
3. **Signing values**: the committed project carries placeholder signing
   values (`TEAMID`), so `Scripts/release/build_release.sh` applies the real
   identity itself via `Scripts/release/signing_env.sh` (environment first,
   then gitignored `Xcode/ReleaseSigning.local.xcconfig`, then the
   machine-wide `~/Config/Local.xcconfig` using `RELEASE_CODE_SIGN_IDENTITY`).

   ```
   CODE_SIGN_IDENTITY = Developer ID Application: Vernon STINEBAKER (TEAMID)
   DEVELOPMENT_TEAM = TEAMID
   NOTARIZATION_KEY_PATH = /Users/<user>/Config/AuthKey_<KEY_ID>.p8
   NOTARIZATION_KEY_ID = <KEY_ID>
   NOTARIZATION_ISSUER = <ISSUER_UUID>
   NOTARIZATION_KEYCHAIN_PROFILE = xcode-notarize
   ```

   `Scripts/release/signing_env.sh` reads the keys as text. Never
   `source` the xcconfig: the unquoted parentheses in an identity name leave
   the variable empty, and `xcodebuild` then fails with "An empty code signing
   identity is not valid".

4. **Credential precedence** (`build_release.sh`):
   - **Preferred (API key):** `NOTARIZATION_KEY_PATH`, `NOTARIZATION_KEY_ID`,
     and `NOTARIZATION_ISSUER` (reads the `.p8` file directly via
     `--key` / `--key-id` / `--issuer`).
   - **Fallback (keychain profile):** `NOTARIZATION_KEYCHAIN_PROFILE`
     (`xcode-notarize`, shared across apps; note that default `store-credentials`
     writes to the Data Protection Keychain, which headless/SSH sessions may not
     be able to read):

     ```bash
     xcrun notarytool store-credentials "xcode-notarize" \
       --apple-id "your@email.com" \
       --team-id "TEAMID" \
       --password "xxxx-xxxx-xxxx-xxxx"
     ```
   - **Legacy (env vars):** `NOTARIZATION_APPLE_ID` + `NOTARIZATION_TEAM_ID` +
     `NOTARIZATION_PASSWORD`.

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
3. Enforces the date-version and commit stamps on the archive plist, re-signs
   the app and embedded CLI, and runs `verify_release_bundle.sh`.
4. Submits the app to notarization as a zip, waits for acceptance, then staples
   and validates the app bundle.
5. Creates a DMG containing that stapled app and a symlink to /Applications,
   then signs the DMG.
6. Submits the DMG to notarization, waits for acceptance, then staples and
   validates it.
7. Runs `spctl --assess` on the final DMG and app bundle.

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

**When the menu bar app is running**, step 1 by `curl` does not hold: the
app owns the server as a child process and restarts it about 1 s after an
exit it did not request. Quit the app first (menu bar → Quit keeps the server
running, → Quit & Stop Server stops both; from a script use `kill -TERM`,
because an AppleScript quit raises a dialog while the server is reachable),
then stop the server if it is still up. Move the old bundle aside rather
than copying over it, copy the new one in with `ditto`, run
`verify_release_bundle.sh` against the installed bundle, and `open -a` the
new app — it starts the server from its own bundle about 1 s after launch.
Finish by confirming one healthy server on 5801 with the original flags.

## Rollback

1. Keep the previous DMG (or the previous `.app` backup).
2. Stop the running server. With the menu bar app running, quit it first —
   same reason as in Upgrade.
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
