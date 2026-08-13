# Library Validation Audit

## Current State

The `Xcode/LLMServerPlus.entitlements` file contains:

```xml
<key>com.apple.security.cs.disable-library-validation</key>
<true/>
```

## Rationale

`disable-library-validation` is required because:

1. **Embedded CLI binary**: The `llmserverplus` CLI is copied into
   `Contents/MacOS/` by a post-build script and signed with the same
   identity. However, the MLX Swift package bundles dynamically loaded
   Metal libraries and framework plug-ins that may not carry matching
   team identifiers.

2. **MLX framework plug-ins**: The MLX-Swift and vMLX dependencies
   load Metal `.metallib` bundles and may dlopen helper libraries
   at runtime. These are built by the Swift Package Manager and do
   not carry Developer ID signatures matching the app's team.

3. **Swift Package Manager frameworks**: SPM-built frameworks in
   `Contents/Frameworks/` are ad-hoc signed during debug builds and
   Developer ID signed during release builds. Under hardened runtime
   with library validation enabled, macOS verifies that every loaded
   dylib/framework is signed by the same team or by Apple. MLX's
   C-bridge libraries may not satisfy this constraint.

## Audit Plan

The `disable-library-validation` entitlement should be removed only
after:

1. A **release build** (not debug) is produced with Developer ID signing.
2. The packaged app is launched from a clean install location (not
   DerivedData).
3. A local MLX model is loaded and a live Metal-backed inference request
   completes successfully.
4. `spctl --assess` passes on the final DMG.

If any of these fail with library validation enabled, retain the
entitlement and document the specific framework/library that caused
the failure.

## Removal Procedure (when ready)

1. Remove the key from `Xcode/LLMServerPlus.entitlements`.
2. Build a release archive: `Scripts/release/build_release.sh --skip-notarize`
3. Copy the app to `/Applications/` (clean location).
4. Launch the app, start the server, load a model, send a test request.
5. If successful, proceed with notarization. If not, restore the
   entitlement and document the failure.
