# AGENTS.md

Instructions for AI agents working on LLMServerPlus.

## Project Context

LLMServerPlus is a focused macOS application that serves local MLX models and proxies to remote providers (OpenAI, Gemini, Anthropic-compatible). It exposes OpenAI-compatible (`/v1/chat/completions`) and Anthropic-compatible (`/v1/messages`) API endpoints.

**Two binaries:**
- `llmserverplus` — pure CLI + server binary. Standalone, no GUI dependency. Run with `serve`, `stop`, etc. Multiple instances can run concurrently on different ports.
- `LLMServerPlusUI.app` — macOS menu bar application. Communicates with the server exclusively via HTTP. Bundles `llmserverplus` inside `Contents/MacOS/`.

**Authoritative API reference:** See `API.md`

**Scope:** Local model serving + remote provider proxying. Supports server-side agentic loops for MCP tools, but no built-in memory, sandbox, voice, or self-hosted non-MCP plugins.

## Before You Plan

**Audit the codebase first.** Before writing an implementation plan or phased upgrade document, search the codebase for every feature you intend to add. Use `grep`, `glob`, and file reads to verify whether each feature already exists, has existing tests, or is already wired end-to-end. Library changelogs and "new feature" lists are not feature gaps — they describe what the library added, not what this project is missing. Only plan work for features that are actually absent. If a feature already exists, note it as "already implemented" and move on — do not create implementation phases for it.

## Upstream Preference (required)

Prefer upstream code over locally maintained work, and prefer upstream default
branches over old pins. Before writing or keeping any local workaround, shim,
fork patch, or reimplementation, verify upstream does not already provide it.

1. **Check upstream before building local.** Before writing code that
   compensates for a dependency gap, fetch the upstream default branch and diff
   it against the pin:
   `git -C <checkout> fetch <upstream> && git -C <checkout> log --oneline <pin>..<upstream>/<branch>`.
   Capabilities that were missing months ago are frequently shipped now.
2. **Keep pins close to upstream.** Divergence is allowed only when it buys
   something upstream lacks. Record exactly what, and re-check the divergence on
   every pin move. The vMLX fork exists solely for BatchEngine, CacheCoordinator,
   and DFlash/DDTree; everything else should come from upstream.
3. **Delete local work upstream has absorbed.** Local code that exists only
   because upstream lacked a capability is debt, not an asset. On any dependency
   bump, diff the old and new upstream trees and remove the corresponding local
   workaround, compat shim, or reimplementation together with its tests. Leave a
   dated note naming the upstream commit that replaced it.
4. **Never delete local code just to silence a failure.** Removing a workaround
   is correct only when upstream genuinely covers the behaviour — prove it with a
   test or a live probe first, and say so in the commit message.
5. **Record every surviving divergence.** Each remaining fork patch or local
   shim needs a stated reason and an exit condition, in `PLAN.md` or `docs/`.
   Prefer upstream-shaped ports: file-for-file with upstream naming, adaptations
   confined to marked compat shims.

Worked example (2026-09-16): `StandaloneMTPDrafterLoader` and the `traits: []`
opt-out were both local accommodations for dependency gaps. Check upstream before
reintroducing either.

## Definition of Done

A task is **not done** until all of the following are true:

### 1. Code Compiles
- `swift build` succeeds with no errors
- `swift test` compiles all test targets

### 2. Tests Pass
- `swift test` passes with zero failures for the default package test suite
- `Scripts/xcode-mlx.sh test` passes for MLX-backed live package tests when the change touches live local inference
- New functionality requires tests per the tiers below

### 3. Test Coverage Requirements

Every change must include appropriate tests:

**Unit Tests** (required for all non-trivial code):
- Pure functions: test input → output for happy path + edge cases
- DTOs/Codable types: encode/decode round-trip
- Parsers/formatters: valid input, malformed input, empty input
- Configuration: defaults, persistence, validation
- Routing: path normalization, route matching

**Integration Tests** (required for any feature involving multiple components):
- HTTP endpoints: full request → handler → response cycle (use mock inference for speed)
- Model discovery: scan real (temp) directory structures
- Provider proxying: mock HTTP server → provider client → response formatting
- MCP: client → server → tool call → response
- Server lifecycle: start → bind → accept request → stop

For API surface changes, request/response mapping changes, or routing changes, add endpoint-level integration or E2E coverage unless there is a concrete reason not to.

**UI Tests** (required for SwiftUI views):
- Onboarding flow: first launch → directory selection → completion → persistence
- Menu bar: status item presence, start/stop toggle, status indicator
- Settings: value changes persist across reopens

### 4. Lint / Typecheck
- Run `swiftlint --strict` — zero errors required
- Run `swiftformat --lint .` — zero formatting issues required
- Run `periphery scan` — review warnings, fix any new unused code
- Run `swift build` to verify no warnings (treat warnings as errors where possible)
- No unused imports, no dead code

### 5. Documentation
- Public API surfaces have clear parameter/return documentation (only if requested)
- README.md updated if user-facing behavior changes
- API.md updated if any CLI command or HTTP endpoint changes

## Code Style

- Follow Swift conventions and existing project patterns
- No comments unless explicitly requested by the user
- Keep functions focused and small
- Prefer protocols and dependency injection over singletons
- Use `actor` for thread-safe state (not classes with locks)
- All DTOs must be `Codable`
- Use Foundation's `JSONEncoder/Decoder`, utilizing cache pools (`ThreadLocal` or singletons) for high-throughput JSON coding.

## File Organization

- One primary type per file
- File name matches the primary type name
- Tests mirror source structure: `Sources/Inference/ModelDiscovery.swift` → `Tests/InferenceTests/ModelDiscoveryTests.swift`

## Source Layout

```
Sources/
  LLMServerModels/     — Codable DTOs, ServerConfig, shared models (no NIO/MLX deps)
  LLMServerCLI/        — CLI parsing, DetachedServerController, ServerLaunchCommandBuilder
  Inference/           — MLX inference engine, model discovery, KV cache
  Providers/           — Remote provider clients (OpenAI, Gemini, Anthropic)
  ServerCore/          — NIO HTTP server, router, all request handlers
  LLMServerUI/         — SwiftUI views, MenuBarViewModel (no ServerCore/Inference deps)
  LLMServerPlus/       — llmserverplus CLI entry point + CLICommandRunner (links everything)
  LLMServerPlusUI/     — LLMServerPlusUI.app entry point + MenuBarController (no ServerCore/Inference)
```

## Common Commands

> Build prerequisite: `swift build`/`swift test` require the Xcode Metal Toolchain component. If a build fails with "cannot execute tool 'metal' due to missing Metal Toolchain", run `xcodebuild -downloadComponent MetalToolchain` once (the Xcode-beta install does not always include it).

```bash
swift build                                # Build all targets
swift test                                 # Run all tests
swiftlint --strict                         # Lint all source files
swiftformat --lint .                       # Check formatting
swiftformat .                              # Auto-fix formatting
periphery scan                             # Find unused code
make install-hooks                         # Install git pre-commit hook

swift run llmserverplus serve              # Start server on default port 5801
swift run llmserverplus serve --port 5802  # Start second instance on 5802
swift run llmserverplus serve --wired-limit 4096  # Set wired memory limit to 4 GB
swift run llmserverplus list               # List available local models
swift run llmserverplus stop               # Stop server on default port
swift run llmserverplus status             # Check server status

# Xcode build (required for live MLX inference)
Scripts/xcode-mlx.sh build
Scripts/xcode-mlx.sh test                  # MLX-backed package tests
Scripts/xcode-mlx.sh test-ui               # noninteractive macOS settings/view tests
Scripts/xcode-mlx.sh test-ui-interactive   # native macOS UI automation (takes desktop focus)
Scripts/xcode-mlx.sh run serve --port 5801 --models-dir /Volumes/EnvoyUltra/models --expose
Scripts/xcode-mlx.sh run serve --port 5802 --models-dir /Volumes/EnvoyUltra/models  # test instance
```

## Multiple Server Instances

`llmserverplus` is fully stateless between instances — each process binds its own port and reads from a shared config file at startup. To run two instances:

```bash
# Long-running primary (reads ~/.llmserverplus/config.json)
llmserverplus serve --port 5801 --models-dir /Volumes/EnvoyUltra/models --expose &

# Ephemeral test instance (isolated config dir)
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest llmserverplus serve --port 5802 &
```

The `status` and `stop` commands always target the port in the loaded config (default 5801). To target a specific instance use curl directly:

```bash
curl -X POST http://127.0.0.1:5802/v1/shutdown
```

**Important: Always shut down test instances when testing is finished.** Test instances consume wired memory, GPU, and disk cache resources. Use `curl -X POST http://127.0.0.1:<PORT>/v1/shutdown` to stop a test instance cleanly. Never `pkill` the production process — use `llmserverplus stop` or `curl -X POST http://127.0.0.1:5801/v1/shutdown`.

**Before `Scripts/xcode-mlx.sh test`:** Stop production on port **5801** (or any server with models loaded). Live `InferenceTests` contend for GPU/Metal with a running instance and can appear hung at 0% CPU. Benchmarks and isolated test servers should use **5802** with a separate config dir.

## Key findings
- `.xcodeproj` uses the Xcode 27.2 JSON format (`project.xcproj`) — edit it directly, then run `xcprojformatter --update LLMServerPlus.xcodeproj` (full reference: workspace root `AGENTS.md`)

## MLX Upstream Follow-Up

The current local inference dependencies are:

**Current pins (2026-10-26 — these supersede the two bullets below):** `mlx-swift` `19601207e9a0de51e03ee6ec0c3c5f3784275075` (`0.32.3`) and vMLX `36de5242a840ac8d4016f7c5c00232422e00d087` on branch `llmserverplus/mlx-swift-0.32.3` (upstream merge `e864ade` plus the RecursiveSI Flint runtime). The move landed for Flint support and broke two call sites, both fixed: `sanitize(weights:metadata:)` is now `throws`, and `UserInput.Video` is now a struct with `.source`. Flint is registered by LLMServerPlus itself in `Sources/Inference/FlintModelRegistration.swift` because the fork ships `FlintModel` without registering it in `LLMTypeRegistry.shared` — delete that file and its `loadContainerForURL` call when the fork registers `flint`. Rollback pair for this move: package `2110394` with vMLX `14a57b4` + mlx-swift `2b5e877`.

- MLX-Swift: official `ml-explore/mlx-swift` pinned at exact revision `2b5e8775270c2047f51f05cb3d87cdeea9a125e3` — the **`0.32.2` tag** (2026-09-28), moved 2026-09-29 (`00db89a`). Contains everything from the former `2bebe4e9` revision pin (PR #450 vendored MLX v0.32.2, #471, #461, #463, #479, #467) plus stream pooling **#472** (the only API break: the `Stream()` initializer is gone — use `Stream.defaultStream`), Distributed support #482, integration-test rework #477, CUDA patch #478, logging shim #484, Cmlx build-artifact exclusion #402, and the fix-custom-io vendored-Cmlx refresh #476. Watch the next tag the same way: bump the fork pin first, then this package, then the full gates.
- vMLX: `vernonstinebaker/vmlx-swift-lm` at `14a57b437738a6c5655b13023417ba6067b8beed` on pin-lane branch **`llmserverplus/mlx-swift-0.32.2`** (moved 2026-09-29, `00db89a`). The pin-lane is `740955f` (the last-pinned `dflash2-foundation` commit: official `mlx-swift-lm` through `c6446cf` 2026-09-15 — tool-call recovery #548, append-only-media KV reuse #515, first-token cache clear #620 — plus BatchEngine/DFlash/DDTree, Gemma Unified, Muse Glimmer, Nemotron Lightning `layers_block_type`, reasoning-event propagation, the DFlash 2 eager path, and the Phase 53 reasoning-span rejection fix) plus the 0.32.2 pin and the `Stream()`→`Stream.defaultStream` compat mirrored from upstream `c043fb3`. **Why a pin-lane:** `dflash2-foundation` tip `90bde27` is in-flight wip tool-call work (Phase 53 continuation) that a pin move must not sweep in; when that wip lands, merge `llmserverplus/mlx-swift-0.32.2` into `dflash2-foundation` (disjoint files) and re-point the package at the merged commit. Known upstream test failures carried as-is (reproduced on pure `c6446cf`, do not fork-patch): `AllowedToolOutputRouterTests` `ordinaryTagLikeTextRemainsAResponse` and `nearProtocolMarkersSuppressWithoutStrippingOrdinaryTags`, broken upstream by #548. **Do not pin fork `main` / vMLX HEAD** (dropped those architectures). **Do not pin `llmserverplus/2026-09-upstream-sync`** — that remote branch is frozen at `8616f2e86f8a2b3f525eaed0df617f0c71d075eb` (the `1a0d059` packed-stateful-decode line + mlx-swift-lm main through 2026-09-11 + the MLX advance cherry-picked from vMLX PR #8). **Never delete or force-push** `llmserverplus/2026-09-upstream-sync`, `llmserverplus/dflash2-foundation`, or `llmserverplus/mlx-swift-0.32.2`. Distributed/shim targets stay dropped; batch-execution serialization from PR #8 was intentionally not taken. Official DFlash exists for Qwen 3.5 and 3.6. Qwen 3.8 DFlash 2 is requestable via `draft_strategy: dflash2` (Phase 29 complete: eager, greedy, text-only; not the default). Native Qwen 3.8 MTP remains the supported speculative path. Rollback pin: `9e80b75d51707b4db0b532d5116bab88306dfa7c` with mlx-swift `0.31.6` (the pre-migration pair); previous pair: package `f7d5bcc` with vMLX `740955f` + mlx-swift `2bebe4e9`. Remaining Phase 48: advance `dflash2-foundation` onto upstream `mlx-swift-lm` `main` (upstream `c043fb3` touches `Evaluate.swift`, which the fork diverges on — expect conflict care), shim audit, and the full local matrix re-run. Fork test gate: run `xcodebuild test -scheme mlx-swift-lm-Package -destination 'platform=macOS' -skipPackagePluginValidation` on the pin-lane checkout — plain `swift test` does not assemble there. The 2026-09-29 pin-lane gate was green modulo documented baseline (external-volume io crash flake, pre-existing `splitAlongBatch`, the two upstream #548 tests).
- `FoundationModelsIntegration`: the fork declares that trait default-on, but LLMServerPlus depends only on `MLXLLM`, `MLXVLM`, `MLXLMCommon`, `MLXEmbedders`, and `MLXHuggingFace`, so the gated `MLXFoundationModels` target is never built and needs no opt-out. **Do not add `traits: []` to the vMLX dependency** — SwiftPM rejects it on this line with `Disabled default traits ... that declares no traits. ... fatalError`, which breaks every build (fixed 2026-09-16, `e1f3628`). Revisit only if the Foundation Models backend work (deferred Phase 9/10) is reactivated.

Migration status (closed 2026-09-13, merge `19702c4`): the MLX-Swift PR #450 gate was met 2026-09-01; vMLX PR #8 was re-pointed at official mlx-swift, then closed without merge on 2026-09-13 — the `osaurus-ai/vmlx-swift-lm` repository has been inactive since May 2026 and is **no longer tracked**. All PR #8 content entered this project through the reconciliation branch and is validated by the full gate battery (`swift test` + `Scripts/xcode-mlx.sh test`, 302/302 + 10/10 live including `MetalStreamOwnershipTests`).

The osaurus-ai/vmlx-swift monorepo (active, daily) continues the osaurus engine lineage — BatchEngine with compiled-decode promotion, DFlash2, DDTree, and a per-architecture B>1 triage. **Policy: quarry, do not pin.** The monorepo vendors its own mlx/mlx-c/mlx-swift in-tree, which would recreate the coupling this migration removed. Port features (DFlash2 for PLAN Phase 29, compiled-decode promotion for Phase 17) by targeted cherry-pick onto this line and run the full validation gates. Re-evaluate a base switch only if `ml-explore/mlx-swift-lm` ships real
continuous batching. **Convergence policy (2026-09-13): the long-term goal
is eliminating the fork line.** Quarry ports must therefore be
upstream-shaped — file-for-file with upstream naming, adaptations confined
to marked compat shims, every divergence recorded in
`docs/dflash2-design-notes.md`. Clean exits in order of preference:
(1) official `ml-explore/mlx-swift-lm` ships an engine covering batching +
block speculation → switch and delete the fork; (2) osaurus releases the LM
libraries as a standalone package consuming official mlx-swift → pin that;
(3) neither → the fork persists as a thin, documented patch set.

## Skills

Apple-published agent skills are installed in `~/.agents/skills/` (exported from Xcode 27 with `xcrun agent skills export`) and are auto-discovered by OpenCode. Load the relevant skill before working in its area — do not rely on training memory for these topics.

- **`swiftui-whats-new-27`** — SDK 27 SwiftUI changes. **Read before fixing any SwiftUI compile error after an SDK bump** — `@State` became a macro and the obvious fix is wrong (`references/state-macro.md`). Also `reorderable()` drag-to-reorder, `swipeActions()` outside `List`, toolbar overflow/visibility, `sheet(item:)` dialogs, `AsyncImage` caching.
- **`swiftui-specialist`** — Idiomatic SwiftUI — dataflow, `@Observable` invalidation, Environment/`@Entry`, animation, `ForEach`/`List` row identity, localization, soft-deprecated APIs.
- **`device-interaction`** — Verify UI on device or simulator — screenshots, UI hierarchy, touch interactions. Use when asked to confirm a UI change actually works.
- **`modernize-tests`** — Modernize tests — migrate XCTest to Swift Testing and adopt current patterns (`@Suite`, `@Test`, `#expect`).
- **`audit-xcode-security-settings`** — Audit and enable Xcode security build settings — compiler warnings, static analyzer checkers, Enhanced Security (pointer authentication, memory tagging, typed allocators, checked pointer arithmetic).
- **`llmchat-mac-settings-ui`** — macOS settings-window and detail-screen design system — sidebar, glass surfaces, uppercase section labels, stat cards, swipe-edit rows.
