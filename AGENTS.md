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

Worked example (2026-10-22): `StandaloneMTPDrafterLoader` was a local
accommodation for a dependency gap and was deleted once upstream #545 covered
the unprefixed Qwen 3.8 MTP sidecar. The `traits: []` opt-out remains rejected
(SwiftPM cannot disable traits this line declares). Check upstream before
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

**Long-term goal (2026-10-29): migrate entirely to upstream.** The end state
for the local-inference stack is a `Package.swift` that depends only on the
official `ml-explore` projects — `mlx-swift` (vendoring MLX core/Cmlx),
`mlx-swift-lm` (the Swift port of `mlx-lm`), and their transitive deps — with
no `vernonstinebaker/vmlx-swift-lm` fork line at all. The fork is a temporary
vehicle for capabilities upstream has not shipped yet (BatchEngine, prefix
CacheCoordinator, SpecDec/DFlash/DDTree, Flint registration, reasoning spans,
tool-call dialect shims). **On every upstream release, re-audit each kept
divergence and delete it as soon as `mlx-swift-lm` provides the capability
natively** — prove coverage with the fork test suite or a live probe first,
and record the upstream commit that replaced it. Do not accumulate local
reimplementations of upstream features; a divergence that survives two
upstream releases without an open tracking issue is debt. The ordered clean
exits and quarry policy are at the end of this section.

The current local inference dependencies are:

- MLX-Swift: official `ml-explore/mlx-swift` pinned at exact revision
  `19601207e9a0de51e03ee6ec0c3c5f3784275075` — the **`0.32.3` tag**
  (2026-09-30). `0.32.2` is the previous pin; `0.32.3` adds the MLXLogger
  fix (#493) and is the floor required by vMLX upstream `390c5fd`.
  **Upstream 2026-10-29: `0.33.0` (2026-10-27) is out** — vendored MLX
  v0.32.4 (#508), `@Sendable` compile/vmap (#469/#481, which deleted
  mlx-swift-lm's 405-line `CompileOverloads` shim in #720), concurrent
  safetensors loading (#462), and a default-on `JACCL` package trait
  (#517, ~1 MB opt-out). Adopting it is PLAN Phase 56; do not add
  `traits: []` to the current 0.32.3 pin (a package that declares no
  traits makes SwiftPM fatalError — same trap as the vMLX line below).
- vMLX: `vernonstinebaker/vmlx-swift-lm`
  `36de5242a840ac8d4016f7c5c00232422e00d087` on pin-lane branch
  **`llmserverplus/mlx-swift-0.32.3`** (2026-10-25). It merges upstream
  `ml-explore/mlx-swift-lm` `main` `991266a` (2026-10-23) — Qwen 3.8
  text/VLM/standalone MTP (#545), GDN q/k L2-norm eps (#633), rotating-KV
  exact prefix rewinds (#622), reused-prefix reporting (#644), KV-cache
  memory (#639), generation observability (#640), component-aware
  checkpoint loading (#679), the tool-call parser fixes (#623/#625/#626),
  and the Qwen3VL cache-rotation mask fix (#706). Adds the RecursiveSI
  `flint` runtime (`model_type: flint`, group-64 affine int4 + int8
  embeddings) with learned attention sinks. The fork still does **not** register `flint` in `LLMTypeRegistry.shared`, so LLMServerPlus registers it in `Sources/Inference/FlintModelRegistration.swift` at load time; delete that file and its `loadContainerForURL` call once the fork registers `flint` upstream.
  — onto the `14a57b4` pin lane, plus the Phase 53 reasoning-span tool-call
  surfacing, the text-only Qwen continuation-state marker, and the Qwen3VL
  text-only mask drop. Kept divergences: BatchEngine,
  CacheCoordinator, SpecDec/DFlash/DDTree, `Generation.reasoning` on the
  public stream, `ToolCallFormat.closingStopStrings`, and the Nemotron
  `layers_block_type` fix. `StandaloneMTPDrafterLoader` was deleted
  2026-10-22: upstream's `Qwen35CheckpointPolicy` loads the unprefixed
  mlx-community MTP sidecar through `MTPDrafterModelFactory`. Fork gate:
  `xcodebuild test -scheme mlx-swift-lm-Package -destination 'platform=macOS' -skipPackagePluginValidation`;
  green modulo the documented `BatchRuntimeTests.continuationStateStacksAlongBatch`
  baseline. **Do not pin fork `main` / vMLX HEAD.** **Never delete or
  force-push** `llmserverplus/2026-09-upstream-sync`,
  `llmserverplus/dflash2-foundation`, `llmserverplus/mlx-swift-0.32.2`, or
  `llmserverplus/mlx-swift-0.32.3`. Native Qwen 3.8 MTP remains the
  supported speculative path; DFlash 2 remains requestable via
  `draft_strategy: dflash2`. Rollback pair: `9e80b75d5` + mlx-swift
  `0.31.6`.
  **Upstream 2026-10-29: `mlx-swift-lm` main advanced to `f5b0677`
  (2026-10-28, ten commits)** — absorption candidates for kept
  divergences: reasoning streaming events (#563, vs
  `Generation.reasoning`), Nemotron 3.5 text models (#712, vs the
  `layers_block_type` fix), absolute-cache-offset attention masks (#728,
  the open Phase 32 Qwen VLM text-only rebuild row), quantized-KV-cache
  prefill (#703). The fork pin-lane has **no new commits** past
  `36de524` — re-audit each of these when advancing (PLAN Phase 56).
- `FoundationModelsIntegration`: the fork declares that trait default-on, but LLMServerPlus depends only on `MLXLLM`, `MLXVLM`, `MLXLMCommon`, `MLXEmbedders`, and `MLXHuggingFace`, so the gated `MLXFoundationModels` target is never built and needs no opt-out. **Do not add `traits: []` to the vMLX dependency** — SwiftPM rejects it on this line with `Disabled default traits ... that declares no traits. ... fatalError`, which breaks every build (fixed 2026-09-16, `e1f3628`). Revisit only if the Foundation Models backend work (deferred Phase 9/10) is reactivated.

Migration status (closed 2026-09-13, merge `19702c4`): the MLX-Swift PR #450 gate was met 2026-09-01; vMLX PR #8 was re-pointed at official mlx-swift, then closed without merge on 2026-09-13 — the `osaurus-ai/vmlx-swift-lm` repository has been inactive since May 2026 and is **no longer tracked**. All PR #8 content entered this project through the reconciliation branch and is validated by the full gate battery (`swift test` + `Scripts/xcode-mlx.sh test`, 302/302 + 10/10 live including `MetalStreamOwnershipTests`).

The osaurus-ai/vmlx-swift monorepo (active, daily) continues the osaurus engine lineage — BatchEngine with compiled-decode promotion, DFlash2, DDTree, and a per-architecture B>1 triage. **Policy: quarry, do not pin.** The monorepo vendors its own mlx/mlx-c/mlx-swift in-tree, which would recreate the coupling this migration removed. Port features (DFlash2 for PLAN Phase 29, compiled-decode promotion for Phase 17) by targeted cherry-pick onto this line and run the full validation gates. Re-evaluate a base switch only if `ml-explore/mlx-swift-lm` ships real
continuous batching. **Convergence policy (2026-09-13, reaffirmed
2026-10-29): the long-term goal is migrating entirely to upstream — official
`mlx-swift` + `mlx-swift-lm`, no fork line — as described at the top of this
section.** Quarry ports must therefore be
upstream-shaped — file-for-file with upstream naming, adaptations confined
to marked compat shims, every divergence recorded in
`docs/dflash2-design-notes.md` with an exit condition. Clean exits in order of preference:
(1) official `ml-explore/mlx-swift-lm` ships an engine covering batching +
block speculation → switch and delete the fork; (2) osaurus releases the LM
libraries as a standalone package consuming official mlx-swift → pin that;
(3) neither → the fork persists as a thin, documented patch set, shrunk at
every upstream release.

## Skills

Apple-published agent skills are installed in `~/.agents/skills/` (exported from Xcode 27 with `xcrun agent skills export`) and are auto-discovered by OpenCode. Load the relevant skill before working in its area — do not rely on training memory for these topics.

- **`swiftui-whats-new-27`** — SDK 27 SwiftUI changes. **Read before fixing any SwiftUI compile error after an SDK bump** — `@State` became a macro and the obvious fix is wrong (`references/state-macro.md`). Also `reorderable()` drag-to-reorder, `swipeActions()` outside `List`, toolbar overflow/visibility, `sheet(item:)` dialogs, `AsyncImage` caching.
- **`swiftui-specialist`** — Idiomatic SwiftUI — dataflow, `@Observable` invalidation, Environment/`@Entry`, animation, `ForEach`/`List` row identity, localization, soft-deprecated APIs.
- **`device-interaction`** — Verify UI on device or simulator — screenshots, UI hierarchy, touch interactions. Use when asked to confirm a UI change actually works.
- **`modernize-tests`** — Modernize tests — migrate XCTest to Swift Testing and adopt current patterns (`@Suite`, `@Test`, `#expect`).
- **`audit-xcode-security-settings`** — Audit and enable Xcode security build settings — compiler warnings, static analyzer checkers, Enhanced Security (pointer authentication, memory tagging, typed allocators, checked pointer arithmetic).
- **`llmchat-mac-settings-ui`** — macOS settings-window and detail-screen design system — sidebar, glass surfaces, uppercase section labels, stat cards, swipe-edit rows.
