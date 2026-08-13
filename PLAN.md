# LLMServerPlus Product Hardening Plan

This is the active, resumable implementation plan for LLMServerPlus after
v0.6.1. It replaces the completed modernization roadmap. The completed MLX
dependency reconciliation, exact current/rollback pins, external upstream
watch items, and evidence history remain in
[`docs/mlx-upstream-migration-plan.md`](docs/mlx-upstream-migration-plan.md).

The product remains a focused macOS local-model server and management app:

- `llmserverplus` is a standalone Swift CLI/server with OpenAI-compatible and
  Anthropic-compatible APIs.
- `LLMServerPlusUI.app` is a menu bar management app that communicates with the
  server exclusively over HTTP.
- Local MLX serving, remote-provider proxying, and server-side MCP loops are in
  scope.
- A full chat workspace, voice capture, image generation, artifact library,
  embedded Python runtime, generic plugin runtime, and hardware-monitor app are
  out of scope unless a separate product decision reopens them.

## Status

Last audited: 2026-08-13.

Current release: `v0.6.1` at `c2d780efd98b16f5999d2368210f8b2adce2a1bf`.

Current runtime pair:

- MLX-Swift: `ml-explore/mlx-swift` declared from `0.31.4`; the lock file
  resolves `0.31.6` at `0bb916c67f4b9e5c682cbe02a42c701c93ab5021`.
- vMLX: `vernonstinebaker/vmlx-swift-lm`
  `dda0d2c49e62b4492ead9379e7ba4760495d150b` on
  `llmserverplus/2026-08-upstream-sync`.

The v0.6.1 runtime has live validation for
`mlx-community/Muse-Glimmer-30B-4bit` and
`mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit`. The isolated
12-model benchmark completed all 36 requests. See
`docs/releases/v0.6.1.md` and `docs/benchmark-matrix.md`.

## Why This Plan Exists

The local `../nativ` audit identified useful product and operational ideas,
but its embedded Python server and workspace features do not fit this project.
The approved opportunities are grouped by track.

These opportunities map to phases below; the Phase Tracker is the authoritative
ordering, not this list. The order is intentional.

**Core track — directly harden the server or its distribution (execute in
order):**

1. Formatting and lint baseline cleanup (Phase 0.5).
2. Secure secret storage and safer exposed-server defaults (Phase 1).
3. Lifecycle, readiness, and UI launch ergonomics (Phase 2).
4. Multi-root model-library discovery and fit guidance (Phase 4).
5. Signed, notarized distribution (Phase 8). In-app auto-update (Sparkle) is
   deferred while the app is for personal use only.

**Deferred candidates — product-decision-gated, best-fit first:**

6. One-click coding-agent and editor integration profiles (Phase 3).
7. Curated, continuously verified MCP catalog (Phase 5).
8. Opt-in durable aggregate metrics (Phase 6).
9. Server-owned routines/scheduler (Phase 7) — weakest fit; orchestration
   territory.

Do not build integrations, downloads, catalogs, or routines that create or
disclose credentials before the secret and exposure work (Phase 1) is complete.

## Verified Current State

Do not replan these as missing:

- Native Swift/NIO server lifecycle, reload, graceful HTTP shutdown, queue
  limits, local model cache, diagnostics, remote providers, and MCP bridge are
  implemented.
- The UI has onboarding, server settings, model discovery, provider and MCP
  configuration, request history, runtime/memory/model diagnostics, and start/
  stop controls through `MenuBarViewModel`.
- Runtime profiles, KV-cache controls, prefix cache policy, DFlash/DDTree,
  request priority, model capabilities, and benchmark scripts are implemented.
- `ModelDiscovery` already reads local `config.json` context limits, detects
  standard tokenizer files, model capabilities, and safetensor presence.
- MCP supports stdio and streamable HTTP, per-server enablement, connection
  health, remote MCP HTTP endpoints, and host-header validation.
- v0.6.1 has an Xcode release bundle that embeds the native server binary and
  MLX Metal resource. The currently deployed application is ad-hoc signed;
  it is not a Developer ID notarized distribution.

Known gaps confirmed during the audit:

- `ServerConfig.authToken` and `RemoteProviderConfig.apiKey` are persisted in
  plaintext JSON. `authToken` is rendered through the settings DTO/UI.
- The default server policy has `allowedOrigins: ["*"]`, no auth token, and
  `trustLoopback: true`. Exposed instances can therefore be accidentally
  unauthenticated and permissive.
- Model scanning expects one configured `organization/model` root. It does not
  recognize Hugging Face cache snapshots, multiple roots, or validate a
  sharded-weight index before listing a model.
- Client setup is documentation-only for OpenCat, Claude Code, and Cursor.
- No MCP catalog or catalog verifier exists.
- No durable server-owned scheduler/routine implementation exists.
- Request logs and live diagnostics exist, but there is no opt-in aggregate
  metrics store with bounded time buckets.
- No Login Items preference, UI port preflight, or production updater exists.

## Operating Rules

- Work one phase at a time. Set exactly one phase to `In Progress` before
  editing its implementation.
- Follow red, green, refactor: add the smallest failing unit/integration/UI
  test first, then implement only enough to pass.
- Preserve the CLI/server as usable without the UI, Keychain, GUI login, or
  network access. UI convenience must never make headless automation depend on
  a GUI secret store.
- Keep the UI HTTP-only. UI code may supervise a child process or read its
  bounded output, but it must use HTTP endpoints for server state and mutation.
- Never place secrets in the repository, test fixtures, benchmark artifacts,
  screenshots, generated integration files under source control, logs, or
  release notes.
- API or persisted-config changes require migration behavior, endpoint-level
  tests, and updates to `API.md`, `README.md`, and release notes.
- UI changes require view-model tests plus `Scripts/xcode-mlx.sh test-ui` when
  the affected flow is UI-testable.
- A test server must use an isolated `LLMSERVERPLUS_CONFIG_DIR`, an unused port,
  and be stopped with `POST /v1/shutdown` after testing.

## Phase Tracker

Phase numbers are stable identifiers; the **Track** column indicates execution
grouping. Execute the Core track in order. Candidate phases require an explicit
product decision before starting.

| Phase | Status | Track | Goal | Depends On |
| --- | --- | --- | --- | --- |
| 0 | Done | Core | Evidence capture and plan replacement | None |
| 0.5 | Done | Core | Formatting and lint baseline cleanup | None |
| 1 | Not Started | Core | Secret persistence and exposed-server safety | Phase 0.5 |
| 2 | Not Started | Core | Lifecycle, readiness, and UI launch ergonomics | Phase 1 |
| 4 | Not Started | Core | Multi-root model library and fit guidance | Phase 2 |
| 8 | Not Started | Core | Signed distribution and notarization | Phases 1, 2 |
| 3 | Deferred | Candidate | Coding-agent and editor integration profiles | Phase 1 |
| 5 | Deferred | Candidate | Curated MCP catalog and verifier | Phase 1 |
| 6 | Deferred | Candidate | Opt-in durable aggregate metrics | Phase 1 |
| 7 | Deferred | Candidate | Server-owned routines | Phase 1 |
| 9 | Deferred | Watch | Foundation Models backend evaluation | Regional availability and API validation |
| 10 | Deferred | Watch | Core AI backend evaluation | Demonstrated model-format value |
| 11 | Watch Only | Watch | Upstream MLX/vMLX migration | External upstream releases |

## Phase 0: Evidence Capture And Plan Replacement

Status: Done (2026-08-12).

Outcome:

- Replaced the completed modernization roadmap with this actionable plan.
- Kept the dependency-reconciliation history and rollback record in
  `docs/mlx-upstream-migration-plan.md` rather than duplicating it here.
- Audited the local Nativ clone without modifying it. Its generated Xcode
  project had a pre-existing uncommitted modification.

## Phase 0.5: Formatting And Lint Baseline Cleanup

Status: Done (2026-08-13).

Goal: make the global verification gate actually pass before feature work
starts.

Context: `swiftformat --lint .` reported 22 pre-existing files requiring
formatting as of 2026-08-12. Every later phase lists it in its required
verification, so the gate is unsatisfiable until this baseline is cleared.

Tasks:

1. Run `swiftformat .` once across the repository.
2. Review the resulting diff hunk by hunk; formatting-only changes are
   expected. If any rule produces a semantic or readability regression, adjust
   the local `.swiftformat` rule configuration instead of hand-editing around
   the formatter.
3. Re-run the gate: `swift build`, `swift test`, `swiftlint --strict`,
   `swiftformat --lint .`, and `git diff --check`.
4. Record the baseline result and the exact before/after file counts in a phase
   note.

Acceptance criteria:

- `swiftformat --lint .` exits clean.
- No behavioral change: the full test suite passes unchanged.

### 2026-08-13 — Phase 0.5 started

Status: In Progress.
Objective: clear the 22-file swiftformat baseline so the global gate is satisfiable.
Commands run: `swiftformat --lint .` → 22 files require formatting.
Next action: run `swiftformat .`, review diff, then run the full gate.

### 2026-08-13 — Phase 0.5 complete

Status: Done.
Commands run and results:
- `swiftformat .` → 22/198 files formatted (all `wrapIfStatementBodies` /
  `wrapIfExpressionBodies`; diff reviewed hunk-by-hunk, formatting-only, no
  semantic changes).
- `swiftformat --lint .` → 0 files require formatting (clean).
- `swiftlint --strict` → 0 violations in 197 files.
- `swift build` → Build complete.
- `swift test` → 234 tests in 26 suites passed.
- `git diff --check` → clean.

Before/after file counts: 22 files required formatting before; 0 after. No
behavioral change: the full test suite passes unchanged. The global verification
gate is now satisfiable for subsequent phases.

## Phase 1: Secret Persistence And Exposed-Server Safety

Status: Not Started.

Goal: prevent accidental credential disclosure and unsafe LAN exposure while
retaining noninteractive CLI automation.

Decisions to make before implementation:

1. Secret reference format. Prefer a stable Keychain account/service naming
   scheme and persist a non-secret reference in configuration. Do not persist a
   Keychain identifier that exposes the secret value.
2. CLI behavior. Environment variables and explicit one-shot command input
   remain supported; a headless process must fail clearly when a requested
   Keychain secret cannot be read.
3. Existing config migration. Legacy plaintext values must be imported once,
   verified, then removed from the next saved config. Do not silently discard a
   secret if Keychain write fails.
4. Exposure policy. `--expose` and a non-loopback `listenHost` must require a
   nonempty auth token and explicit CORS origins, unless a narrowly named,
   deliberate insecure-development override is selected. The override must not
   become a default or be available in onboarding by accident.
5. Loopback policy. Keep loopback convenience configurable, but ensure UI copy
   and API docs accurately say whether it bypasses bearer authentication.

Existing code to inspect first:

- `Sources/LLMServerModels/ServerConfig.swift`
- `Sources/LLMServerModels/RemoteProviderConfig.swift`
- `Sources/LLMServerModels/SettingsDTO.swift`
- `Sources/LLMServerModels/SettingsPatchDTO.swift`
- `Sources/ServerCore/RequestPolicy.swift`
- `Sources/ServerCore/SettingsHandler.swift`
- `Sources/LLMServerPlus/CLICommandRunner.swift`
- `Sources/LLMServerUI/AppStateStore.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Tests/ModelTests/ServerConfigTests.swift`
- `Tests/ServerCoreTests/RequestPolicyTests.swift`
- `Tests/UITests/MenuBarViewModelTests.swift`

TDD tasks:

- Add a `SecretStoring` protocol with an in-memory fake and a Keychain-backed
  implementation. Test read, create, update, delete, malformed data, and
  Keychain failure behavior without using the real user Keychain.
- Add migration tests for legacy `auth_token` and provider API-key values:
  successful migration, unavailable Keychain, missing legacy values, idempotent
  repeat load, and save-after-migration removal from JSON.
- Add config validation tests for loopback, exposed address, wildcard CORS,
  token presence, explicit insecure override, and patch/reload behavior.
- Add request-policy tests proving valid/invalid bearer tokens, public health,
  configurable loopback behavior, and constant-time token equality through a
  dedicated comparator.
- Add endpoint-level tests for invalid exposed settings returning a typed,
  actionable 4xx response rather than starting an unsafe server.
- Add UI/view-model tests for token generation, masked token state, migration
  warning, exposure acknowledgement, and settings persistence.

Implementation tasks:

1. Add a small `LLMServerModels` secret-reference DTO. Keep raw secret material
   out of `SettingsDTO`, `/v1/settings`, request logs, and diagnostics.
2. Add a `Security`-based Keychain adapter in a UI/CLI-support layer that uses
   Data Protection Keychain and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
   Keep the model DTOs free of Security framework imports.
3. Generate tokens with `SecRandomCopyBytes`; encode URL-safe random data; do
   not use `UUID` except as a documented last-resort failure path.
4. Resolve secrets at every configuration entry point, not just one: the CLI
   path (`CLICommandRunner.loadConfig` in
   `Sources/LLMServerPlus/CLICommandRunner.swift`), the UI path
   (`FileAppStateStore.loadConfig` in
   `Sources/LLMServerUI/AppStateStore.swift`), and the settings patch merge in
   `Sources/ServerCore/SettingsHandler.swift`. Support environment variables at
   higher precedence for automation. Return a descriptive configuration error
   when a required reference cannot resolve.
5. Migrate legacy plaintext values atomically: write Keychain first, update the
   config without plaintext second, and retain legacy config unchanged if either
   operation fails.
6. Add server config validation applied at CLI start, HTTP settings patch, UI
   save/onboarding completion, and SIGHUP reload. Do not rely on UI validation
   alone.
7. For exposed instances, default CORS to no origins until origins are entered;
   preserve `allowedOrigins: ["*"]` only for explicit legacy loopback configs
   after documenting its behavior.
8. Use a bytewise constant-time token comparison. Normalize only the configured
   token at load time; do not trim an inbound bearer token before comparison.
9. Update `API.md`, `README.md`, settings help, onboarding copy, and a release
   note. Document the migration and headless environment-variable alternatives.

Acceptance criteria:

- A newly exposed server cannot start without a bearer token and an explicit
  CORS policy, absent an intentionally named unsafe override.
- Plaintext legacy secrets are migrated safely and are not reserialized.
- Settings and diagnostics never return raw secret values.
- CLI/provider workflows still work with environment-provided credentials.
- Existing loopback users receive an intentional, documented compatibility path
  rather than a silent breaking config change.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Phase 2: Lifecycle, Readiness, And Launch Ergonomics

Status: Not Started.

Goal: make server management predictable without coupling the UI to server
internals.

Existing code to inspect first:

- `Sources/LLMServerCLI/DetachedServerController.swift`
- `Sources/LLMServerPlus/CLICommandRunner.swift`
- `Sources/ServerCore/LLMServer.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Sources/LLMServerUI/OnboardingView.swift`
- `Tests/IntegrationTests/ServerLifecycleTests.swift`
- `Tests/UITests/MenuBarAppProcessTests.swift`

TDD tasks:

- Add pure tests for port availability classification: valid available IPv4/IPv6,
  address in use, invalid port, and invalid host. Treat the result as advisory.
- Add lifecycle integration tests that start an isolated embedded/bundled
  server, await liveness, verify an authenticated non-public route, request
  shutdown, and assert the child exits.
- Add UI/view-model tests for a port-conflict warning, start failure rendering,
  unexpected process exit state, and optional launch-at-login state.
- Add a release smoke test that exercises the app bundle's embedded
  `Contents/MacOS/llmserverplus`, not only a SwiftPM executable.

Implementation tasks:

1. Add a Darwin bind preflight utility used only by the UI before start/save.
   The actual bind in `LLMServer` remains authoritative because the port may be
   claimed after preflight.
2. Preserve `/health` as a cheap, model-independent liveness endpoint. Add
   `/ready` only if there is a real asynchronous initialization state that
   cannot be represented by liveness; readiness must not claim that all
   on-demand models are loaded.
3. Build on the existing log redirection in
   `DetachedServerController.configureLogging`, which already writes the child
   server's stdout/stderr to `~/.llmserverplus/server.log`. Add bounded
   retention/rotation and surface recent lines through an HTTP-backed
   diagnostic route or a clearly isolated supervisor DTO. Do not add a parallel
   ring buffer, and never make SwiftUI depend on in-process server state.
4. Report unexpected child termination, last exit status, and restart guidance
   in the UI while preserving the existing graceful shutdown endpoint first.
5. Add an opt-in Login Items setting using `SMAppService.mainApp`. It launches
   the UI manager, which may then use its normal HTTP lifecycle workflow; do not
   introduce a hidden launchd daemon.
6. Document how port conflicts, `/health`, shutdown, and login-item approval
   behave.

Acceptance criteria:

- The UI warns clearly before a known port conflict and still handles race-time
  bind failures safely.
- The bundled app lifecycle has a repeatable smoke test with no leaked child
  server process.
- Login at launch is user-controlled and reflects macOS approval state.
- Logs and exit details are bounded and never contain request bodies or secrets.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
Scripts/xcode-mlx.sh build --release
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Phase 4: Multi-Root Model Library And Fit Guidance

Status: Not Started.

Goal: make model discovery robust for ordinary MLX/Hugging Face layouts while
preserving the existing configured-root model IDs and server safety boundaries.

Decisions to make before implementation:

- Whether Hugging Face cache snapshots are list-only or valid serving roots.
  Never serve a snapshot through a symlink path that escapes an approved root
  without explicit configuration.
- Whether model download is in scope. Initial work is discovery and guidance
  only; add downloads only after an authenticated, resumable, testable design
  is approved.
- How model IDs remain stable if the same repository exists in multiple roots.
  Include source/root identity in UI metadata but do not change existing
  OpenAI model IDs without a compatibility design.

Existing code to inspect first:

- `Sources/Inference/ModelDiscovery.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/LLMServerModels/ModelInfo.swift`
- `Sources/LLMServerModels/ModelCapabilities.swift`
- `Sources/ServerCore/ModelsHandler.swift`
- `Sources/LLMServerUI/LocalModelInfo.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `Tests/InferenceTests/ModelDiscoveryTests.swift`
- `Tests/IntegrationTests/ModelDiscoveryIntegrationTests.swift`

TDD tasks:

- Add fixtures for standard configured roots, HF cache `models--org--repo`
  snapshots, `HF_HOME` and `HF_HUB_CACHE` precedence, additional roots,
  duplicate IDs, symlinked snapshots, missing tokenizer, missing weights, and
  incomplete safetensor shards.
- Add tests for `model.safetensors.index.json`: every declared shard must exist
  before the model is considered valid. Keep single-file safetensors support.
- Add tests for path containment when a root or snapshot is symlinked.
- Add tests proving size and fit estimates resolve Hugging Face blob symlinks
  to their target file sizes; the current `directorySize` implementation counts
  the symlink entry itself, which miscounts cache layouts.
- Add unit tests for memory-fit estimates using model size, quantization/group
  metadata, machine memory, cache limits, and an explicitly documented safety
  headroom. Label every result as heuristic.
- Add integration tests for the model-listing endpoint and UI view model across
  multiple roots, including user-visible ambiguity messages.

Implementation tasks:

1. Add a `ModelSearchPaths` config value with a primary serving root plus
   deduplicated additional read-only discovery roots. Preserve
   `modelsDirectory` as the default serving root for API compatibility.
2. Discover standard MLX directories and Hugging Face snapshots without loading
   weights. Recognize cache roots from `HF_HUB_CACHE`, then `HF_HOME`, only when
   explicitly enabled or added as roots.
3. Validate all shards through the index before exposing a model as loadable.
   Surface incomplete/corrupt state in diagnostics/UI, not as a generic
   unsupported model type.
4. Extend metadata with source/root, modification time, quantization/group size,
   parameter count where available, memory-fit guidance, and loadability reason.
   Do not assert that a heuristic fit estimate guarantees successful inference.
5. Update the model UI to group by root/source, show capability and fit badges,
   and clearly distinguish a discoverable model from a server-loadable one.
6. Enforce serving-root containment in `MLXService` and draft-model resolution.
   Additional discovery roots must not become executable model paths until that
   policy is intentionally supported and tested.
7. Document model layouts, cache discovery, complete-shard behavior, and the
   difference between discovery and supported vMLX loadability.

Acceptance criteria:

- Existing `organization/model` discovery and API IDs remain stable.
- Users can inspect compatible Hugging Face cache snapshots and multiple roots.
- Incomplete sharded models are never offered as loadable.
- Path traversal and symlink escape attempts cannot load models outside an
  approved serving root.
- Fit guidance is transparent, conservative, and explicitly heuristic.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Phase 8: Signed Distribution And Notarization

Status: Not Started.

Goal: turn the current local deployment flow into a reproducible, verifiable
production distribution for the UI app. In-app auto-update (Sparkle) is
deferred while the app is for personal use only; revisit if and when wider
distribution is needed.

Scope constraints:

- In-app updates are deferred. The app is currently for personal use only; add
  Sparkle/in-app auto-update only if and when wider distribution is warranted.
- The standalone CLI needs its own signed archive/Homebrew distribution plan.
- Do not check certificates, private keys, notarization credentials, EdDSA
  private keys, appcasts, or exported archives into the repository.
- Do not weaken hardened runtime or library validation merely to make signing
  pass. Any entitlement change needs packaged-app MLX validation.

Existing code to inspect first:

- `project.yml`
- `Xcode/Info.plist`
- `Xcode/LLMServerPlus.entitlements`
- `Scripts/xcode-mlx.sh`
- `docs/releases/v0.6.1.md`
- `.github/workflows/ci.yml`

TDD and release-contract tasks:

- Add script tests or deterministic dry runs for archive paths, required
  environment variables, version/tag agreement, missing signing material, and
  absence of secret files in the archive.
- Add a release smoke test that validates the outer bundle and every nested
  Mach-O executable/framework, the embedded Metal bundle, expected version,
  and isolated `/health` plus authenticated-route lifecycle.
- Add a Gatekeeper/notarization verification step against the final stapled DMG
  on a clean test location.

Implementation tasks:

1. Harden the existing version injection instead of adding a new one:
   `project.yml` already sets `CFBundleShortVersionString` and
   `CFBundleVersion` from the git tag/commit in a post-build script. Verify
   tag/commit agreement, fail release builds when git metadata is missing or
   the tree is dirty, and confirm tracked plist files are never mutated.
2. Add Developer ID signing configuration via ignored local/CI xcconfig or
   environment values. Sign nested executable/framework content inside-out,
   then sign the outer application with hardened runtime and timestamp.
3. Add archive, DMG, notarization, stapling, and assessment scripts under
   `Scripts/release/`. Make each script fail closed on missing credentials or
   unsigned nested code.
4. Add a release CI workflow that uses temporary keychains, restricted file
   permissions, explicit secret presence checks, and artifact retention.
5. Add a separate CLI release artifact plan and document that it is not updated
   by the UI updater (when one exists).
6. Audit `com.apple.security.cs.disable-library-validation` against the
   Developer ID/notarized bundle. Remove it only after live MLX serving from the
   final packaged app passes; retain it with a documented rationale otherwise.
7. Update install, upgrade, rollback, signing, and incident documentation.

Acceptance criteria:

- A clean checkout plus authorized CI secrets can produce a signed, notarized,
  stapled DMG and verify it before publication.
- The installed packaged application serves local MLX models, including a live
  Metal-backed request, after Gatekeeper assessment.
- Rollback is a documented prior signed release, not an ad-hoc bundle copy.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
Scripts/xcode-mlx.sh build --release
swiftlint --strict
swiftformat --lint .
periphery scan
Scripts/release/verify_release_bundle.sh <path-to-app>
```

## Deferred Candidate Phases

The phases below are **not** part of the core track. Each requires an explicit
product decision before starting. They are ordered best-fit first; the highest
is a natural extension of the server's existing use, the lowest is orchestration
territory that sits least comfortably inside a focused inference server.

### Phase 3: Coding-Agent And Editor Integration Profiles

Status: Deferred.

Fit rationale: strong fit because the product's primary consumers are coding
agents and editors, but it is convenience glue rather than a capability gap.

Goal: let users generate isolated, reviewable connection profiles for common
tools without overwriting unmanaged user configuration.

Initial supported targets, in implementation order:

1. Claude Code and OpenCode.
2. Codex, Pi, Aider, Goose, and Continue.
3. Zed and OpenClaw.
4. Cursor, Cline, VS Code, JetBrains, and other tools only when their current
   configuration contract can be verified without writing fragile global files.

Existing code to inspect first:

- `README.md` client recipes.
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Sources/LLMServerModels/ModelInfo.swift`
- `Sources/LLMServerModels/ModelCapabilities.swift`
- `API.md`

TDD tasks:

- Add pure profile-rendering tests for every tool. Assert endpoint path,
  selected model ID, auth environment variable name, capability-dependent
  fields, escaping, and output syntax.
- Add filesystem tests that create profiles in a temporary application-support
  directory and never touch real dotfiles.
- Add merge/non-destructive tests for formats that permit structured merge;
  fail with an explanation instead of overwriting malformed or user-managed
  config.
- Add tests for token references: generated profiles must reference an
  environment variable or user-selected Keychain export path, never write the
  raw server token into a file.
- Add view-model tests for available tools, selected model validation, preview,
  copy, write, and launch command generation.

Implementation tasks:

1. Introduce `IntegrationProfile` models and a renderer per target under a new
   UI-support module. Keep renderers pure and file I/O in a narrow manager.
2. Generate owned files under
   `~/Library/Application Support/LLMServerPlus/Integrations/` by default.
   Give users an explicit export/copy action before modifying a tool's global
   configuration.
3. Model endpoint selection from actual server settings: OpenAI base URL,
   Anthropic base URL, host/port, TLS state if added later, selected model, and
   capabilities. Do not hardcode port 5801.
4. For tools requiring a persistent token, create a named environment variable
   and provide terminal launch commands. Do not display the token in command
   history or profile previews.
5. Add a Settings/Integrations section that presents support level, current
   detection state, generated-file location, preview, copy, export, and restore
   guidance. External tool launching is optional and must use quoted arguments.
6. Update the client recipes in `README.md` to point to generated profiles and
   retain manual setup instructions.

Acceptance criteria:

- Generated profiles are deterministic, syntactically valid, and isolated from
  user-owned configuration by default.
- A user can connect at least Claude Code, OpenCode, Codex, Pi, Aider, Goose,
  Continue, Zed, and OpenClaw with the configured server/model.
- No generated file or UI preview includes a raw bearer token.
- External-tool version drift produces a visible unsupported/out-of-date state,
  not a silent destructive rewrite.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 5: Curated MCP Catalog And Verification

Status: Deferred.

Fit rationale: the app already hosts MCP; a catalog is a browse/install
convenience layer, lower priority than the core hardening track.

Goal: offer a small, pinned, continuously verified catalog of MCP server
templates on top of the existing MCP transport/runtime.

Scope constraints:

- The catalog is a convenience layer over existing `MCPServerConfig`, not a new
  plugin system.
- Catalog entries must not ship credentials, request broad filesystem access by
  default, or execute arbitrary installers silently.
- Start with stdio templates. Streamable HTTP templates require an explicit URL
  and follow the existing SSRF/host policy review.
- Do not add Nativ-style "kits" that only inject prompt text. Any future bundle
  must explicitly enable its tools and show the effective tool set.

Existing code to inspect first:

- `Sources/LLMServerModels/MCPModels.swift`
- `Sources/Inference/MCPService.swift`
- `Sources/ServerCore/MCPServersHandler.swift`
- `Sources/LLMServerUI/MCPServerFormSheet.swift`
- `Sources/LLMServerUI/MCPServerCard.swift`
- `Tests/InferenceTests/MCPServiceTests.swift`
- `Tests/IntegrationTests/MCPIntegrationTests.swift`
- `Tests/IntegrationTests/MCPProxyIntegrationTests.swift`

TDD tasks:

- Add Codable and validation tests for catalog schema: stable ID, display data,
  source URL, command, pinned arguments/version, required environment-variable
  names, working-directory requirements, and security notes.
- Add tests converting a catalog template into `MCPServerConfig` without
  materializing secret values.
- Add a verifier fixture server and CI script tests for initialize, `tools/list`,
  timeout, zero tools, bad JSON-RPC, required placeholder environment values,
  and a deliberately skipped entry with documented reason.
- Add UI/view-model tests for browsing, inspecting security notes, selecting a
  template, entering required values, and adding it through the existing server
  settings endpoint.

Implementation tasks:

1. Add a versioned catalog JSON resource and a narrow `MCPCatalogEntry` model.
   Begin with a handful of well-understood, non-secret templates.
2. Store catalog command versions immutably where the launcher supports it.
   Do not use floating package versions in default templates.
3. Build a Python or Swift verifier under `Scripts/` and a CI workflow that
   starts each non-skipped stdio entry in a temporary working directory,
   performs MCP initialize, and requires at least one listed tool.
4. Add a browse/import UI that shows the exact command, arguments, required
   environment variable names, source URL, permissions/risks, and any required
   executable before the user saves it.
5. Reuse existing MCP server health and error reporting. A catalog install is
   not considered successful until the configured server connects and lists
   tools through the existing runtime.
6. Document entry contribution, pinning, local verification, and security
   review rules.

Acceptance criteria:

- Every catalog entry is machine-validated in CI or has a recorded, reviewed
  skip reason.
- Importing an entry is transparent, reversible, and never stores plaintext
  credentials in catalog data.
- Existing manual MCP configuration remains fully supported.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
python3 Scripts/verify_mcp_catalog.py
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 6: Opt-In Durable Aggregate Metrics

Status: Deferred.

Fit rationale: borderline scope creep. The app already has request logs and an
Insights view; a metrics database is analytics-product surface area and should
only proceed on an explicit product decision.

Goal: complement bounded request logs with privacy-aware aggregate operational
metrics without adding latency to streaming inference.

Decisions to make before implementation:

- Persistence dependency. Choose between Apple's system `SQLite3` module (no
  new package dependency) and a pinned SwiftPM SQLite package. Neither exists
  in `Package.swift` today. Record the choice and rationale in the phase notes
  before writing store tests. Do not introduce a generic ORM either way.

Design constraints:

- Metrics are opt-in and local-only by default. No telemetry upload is part of
  this phase.
- Record data at server lifecycle/inference boundaries, not by buffering or
  reparsing SSE response bodies.
- Do not store prompts, completions, bearer tokens, provider keys, tool
  arguments, or raw response bodies.
- Use a native, single-writer SQLite/WAL actor if durable queries are required;
  do not introduce a generic ORM without a demonstrated need.
- Retention, clear/export behavior, and database path are explicit configuration
  with safe defaults.

Existing code to inspect first:

- `Sources/ServerCore/RequestLogStore.swift`
- `Sources/ServerCore/RequestHandler.swift`
- `Sources/ServerCore/OpenAIHandler.swift`
- `Sources/Inference/GenerationSessionManager.swift`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/LLMServerModels/InsightsStats.swift`
- `Sources/LLMServerUI/InsightsViews.swift`
- `Tests/IntegrationTests/LogFetchIntegrationTests.swift`
- `Tests/ServerCoreTests/RequestLogStoreTests.swift`

TDD tasks:

- Add an in-memory metrics-store fake and SQLite-backed store tests for schema
  creation/migration, idempotent request IDs, aggregate bucketing, retention,
  clear/export, and concurrent writer safety.
- Add inference lifecycle tests for successful/failed/cancelled local and
  provider requests, queue wait, TTFT, total duration, completion tokens when
  available, and model/backend/provider labels.
- Add endpoint integration tests for date/model filters, empty state, bounded
  response size, disabled metrics, and authorization.
- Add UI tests for opt-in state, aggregate rendering, clear/export confirmation,
  and no raw prompt display.

Implementation tasks:

1. Define an intentionally small event schema: timestamp bucket, request ID
   hash or opaque ID, endpoint class, local/remote backend, model/provider,
   outcome, status class, queue duration, TTFT, total duration, and tokens only
   when the server receives reliable usage data.
2. Add `metricsEnabled`, retention, and storage configuration. The default is
   disabled to preserve existing privacy behavior.
3. Implement a dedicated actor that batches durable writes off the streaming hot
   path and handles database failure by disabling only metrics, not inference.
4. Add read-only aggregate diagnostics endpoints with time range and model
   filters. Reuse the current Insights UI rather than creating a separate
   analytics workspace.
5. Expose clearly qualified metrics: missing usage, partial stream completion,
   and cache counters must never be presented as authoritative when unavailable.
6. Document data fields, storage path, retention, opt-in, export, and deletion.

Acceptance criteria:

- A disabled metrics store causes no database access on request paths.
- Enabled metrics survive server restart, remain bounded by retention, and do
  not contain prompts or secret values.
- Aggregates match deterministic test event fixtures and do not change response
  content or streaming behavior.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 7: Server-Owned Routines

Status: Deferred.

Fit rationale: weakest match. Scheduled prompt jobs with persisted results,
cron, and run history are orchestration/workflow territory that sits least
comfortably inside a focused inference server. Reconsider only if there is an
explicit decision to add a server-side scheduling layer; otherwise the natural
home for job scheduling is a client (coding agent, chat app) over the existing
APIs.

Goal: provide durable scheduled and API-triggered inference jobs without
requiring a foreground UI, chat workspace, or filesystem handoff.

Preconditions (if reactivated):

- Phase 1 is required, so API-triggered routines have a safe authentication
  story.
- Phase 5 is required only if a routine can opt into MCP tools; routines must
  record the exact configured tool policy, not merely append instructions to a
  prompt. A routines implementation without MCP tool support may ship first.
- Phase 6 is required only if run aggregate metrics are expected in Insights.

Design decisions required before code:

1. Scheduler ownership. Prefer a server actor with persisted schedules and a
   launchd wrapper only when the server must run while the UI is absent. Do not
   launch a GUI executable to service a routine.
2. Trigger model. Initial triggers may be interval/cron-like schedule and an
   authenticated API request. Webhooks/outbound notification delivery require a
   separate retry/security design.
3. Result handling. Store bounded structured run records and optional response
   text only when explicitly enabled. Default to metadata and a result reference
   rather than retaining sensitive model output indefinitely.
4. Tool policy. Default to no MCP tools. A routine that enables tools must name
   allowed server/tool prefixes, be visible in diagnostics, and use the same
   consent/security policy as server-side agent loops.

TDD tasks:

- Add Codable/validation tests for routine ID, model, prompt policy, schedule,
  enabled state, timeout, auth, retention, and explicit tool allowlist.
- Add deterministic scheduler tests using an injected clock: next-run
  calculation, missed-run policy, disable/delete, duplicate trigger idempotency,
  restart recovery, and daylight-saving behavior.
- Add integration tests for authenticated trigger execution with mock inference,
  disabled/missing model, timeout/cancellation, persisted result status, and
  non-blocking concurrent API requests.
- Add security tests proving routine API endpoints require normal request auth
  and cannot select arbitrary filesystem paths, secrets, or unapproved tools.
- Add UI/view-model tests for create/edit/disable/delete and run-history state
  only after server APIs are stable.

Implementation tasks:

1. Add routine DTOs and a server-owned persistence actor. Keep schedule parsing
   and next-run calculation pure/testable.
2. Implement a bounded scheduler actor and controlled execution queue that uses
   the existing `ModelService`/queue system. Avoid bypassing configured slots,
   cache policy, provider routing, or request logging.
3. Add authenticated CRUD and trigger endpoints under `/v1/routines`; document
   exact request/response shapes in `API.md`.
4. Add result and error records with duration, model/provider, routine revision,
   and sanitized summary. Do not log secret-bearing prompt substitutions.
5. Add optional notification/webhook work only after a signed request and retry
   design is approved; it is not required for the initial phase.
6. Add a modest management UI section after endpoint integration tests pass.
7. Add an isolated lifecycle test that starts the daemon, persists a due
   routine, executes through mock inference, restarts, and verifies no duplicate
   run occurs.

Acceptance criteria:

- Routines execute with the same model, provider, auth, queue, and MCP policy
  enforcement as ordinary server requests.
- Scheduled execution does not require a foreground UI.
- API triggering is authenticated, idempotent, and produces bounded results.
- Disabled, deleted, or invalid routines cannot execute after restart.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Deferred And Watch Items

### Foundation Models Backend

Status: Deferred.

Apple Intelligence remains unavailable in the deployment region. The vMLX
`FoundationModelsIntegration` trait is intentionally disabled in `Package.swift`
because it drifted against the macOS 27 SDK. Reconsider only when regional
availability and a compatible upstream API are both present. The backend must be
explicitly selected, tested with fakes, and never replace MLX by default.

### Core AI Backend

Status: Deferred.

There is no demonstrated Core AI path that serves the project's Hugging Face
safetensors models better than MLX. Reopen only after direct SDK validation
shows compatible model loading and benchmark evidence for latency, memory, and
stability.

### MLX/vMLX Upstream Migration

Status: Watch Only; not a release blocker.

Track MLX-Swift PR #450 and vMLX PR #8 in
`docs/mlx-upstream-migration-plan.md`. Do not point dependencies at a floating
branch. When both a reviewed upstream replacement and an immutable revision are
available:

1. Read the migration plan's current/rollback records.
2. Create an isolated dependency-update branch/worktree.
3. Run `swift test` and `Scripts/xcode-mlx.sh test` before changing pins.
4. Test the configured live model through two warm-session requests.
5. Run the benchmark matrix on an isolated server and compare it to the recorded
   baseline.
6. Retain a normal dependency-pin rollback; never force-push a dependency fork.

## Global Verification And Release Gate

Every nontrivial phase must finish with the applicable subset of this gate.
Failures must be recorded in the active phase notes with whether they predate
the change.

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
git diff --check
```

Known baseline qualification: Phase 0.5 cleared the pre-existing formatting
baseline (22 files, 2026-08-13). `swiftformat --lint .` now exits clean; all
phases must keep it that way. `periphery scan` warnings require review; fix any
new warning introduced by the active phase.

When a phase touches live inference, local model discovery, model loading,
embedded resources, or release packaging, also run:

```bash
Scripts/xcode-mlx.sh build --release
```

Use `docs/benchmark-matrix.md` as the authoritative benchmark list. Start test
instances on an unused port with `LLMSERVERPLUS_CONFIG_DIR` set to a temporary
directory, and stop them through `POST /v1/shutdown`.

## Resumption Protocol

Before resuming any phase:

```bash
git status --short
git diff --check
git log --oneline -10
```

Then:

1. Read this plan's phase tracker and the full active phase.
2. Read `AGENTS.md`, `API.md`, and the listed existing-code files before
   proposing implementation work.
3. Search the codebase for the intended capability and tests. A Nativ feature is
   not evidence that LLMServerPlus lacks it.
4. Record the phase as `In Progress` and add a dated note before editing.
5. Add failing tests, implement minimally, then run the phase gate.
6. Update the active phase note immediately after a decision, test result,
   benchmark, migration, release, or blocker; do not defer notes to session end.

## Active Phase Note Template

Copy this under the active phase and keep it current. Do not erase prior dated
notes; append corrections when needed.

```text
### YYYY-MM-DD — Agent/session

Status: In Progress | Blocked | Done
Objective: <one precise objective>
Decisions: <approved choices and rejected alternatives>
Changed files: <paths, or none>
Tests added/changed: <names, or none>
Commands run: <exact command and result>
Live server: <port/config dir; shutdown state>
External state: <dependency SHA, release URL, secret-free reference, or none>
Next action: <single smallest action>
Blocker: <exact error and needed decision, or none>
```

## Handoff Checklist

Before ending a session, ensure the active phase note includes:

- Current status and the single next action.
- All changed files and whether they are committed, staged, or uncommitted.
- Tests added/updated and the final result of each command run.
- Any known pre-existing validation failure versus a failure introduced by the
  active work.
- Active server processes, ports, config directories, and confirmation that test
  servers were shut down.
- Exact dependency revisions, release artifact paths, or external URLs needed
  to resume, with no secret values.
- Questions that require a product/security decision before work can continue.
