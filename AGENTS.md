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

# Regenerate Xcode project after project.yml changes
xcodegen generate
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
- `.xcodeproj` is auto-generated by `xcodegen generate` from `project.yml` — never edit it directly

## MLX Upstream Follow-Up

The current local inference dependencies are:

- MLX-Swift: official `ml-explore/mlx-swift` declared from `0.31.4` (the lock file currently resolves `0.31.6`)
- vMLX: `vernonstinebaker/vmlx-swift-lm` at `1a0d059e1693d3062180e060d239941520275c35` on `fix/batchengine-packed-stateful-decode` (packing trial on top of `9e80b75` / `llmserverplus/2026-08-17-upstream-sync`). It keeps the required BatchEngine, CacheCoordinator, and DFlash/DDTree delta on top of `ml-explore/mlx-swift-lm` main through 2026-08-14, and adds `qwen3_5`-family MTP speculative decoding (used by Qwen 3.6 and 3.8), protocol-aware thinking budgets, rejected tool-call events, tied-embedding sanitization, and video `UserInput`. Muse Glimmer, Nemotron 3.5 Lightning, framed protocol batch decode, and continuation-state reuse remain. Official DFlash exists for Qwen 3.5 and 3.6. Qwen 3.8 DFlash 2 exists upstream; LLMServerPlus does not load it until PLAN Phase 29. Native Qwen 3.8 MTP remains the supported speculative path. Rollback pin: `9e80b75d51707b4db0b532d5116bab88306dfa7c`.
- LLMServerPlus opts out of vMLX's default-enabled `FoundationModelsIntegration` trait (`Package.swift` `traits: []`); the deferred `MLXFoundationModels` target (Foundation Models backend) is not built. Re-enable only if that work is reactivated and the fork compiles against the then-current FoundationModels API.

Track the following upstream dependency changes as external follow-up, not as a blocker for the current pinned pair:

1. MLX-Swift PR #450 — merged 2026-09-01 (`ab924c82`, vendored MLX v0.32.2).
   No tagged release contains it yet (latest remains `0.31.6`). Upstream
   `main` also carries the wired-memory ticket-lifecycle fix (#471,
   2026-09-11), a compiled-function deadlock/compiler-cache race fix (#461),
   and a `StreamOrDevice.stream(_:)` argument fix (#463).
   https://github.com/ml-explore/mlx-swift/pull/450
2. vMLX PR #8 — re-pointed at official `ml-explore/mlx-swift` `ea8a17969`
   on 2026-09-12 (PR head `abfc442`); the prior fork pin's commits were
   pre-merge versions of PR #450 and are superseded. The PR itself is still
   open in osaurus-ai. https://github.com/osaurus-ai/vmlx-swift-lm/pull/8

After both changes are available, evaluate an upstream vMLX migration with
exact release or immutable revision pins. Do not point either dependency at a
floating branch. Run `swift test` and `Scripts/xcode-mlx.sh test` before
changing the current pair. The live `MetalStreamOwnershipTests` must complete
two requests using the configured model path.

Upstream recheck 2026-09-12: the migration gate is now satisfied and the
advance is staged for review, not yet on `main`:

- Reconciliation branch `vernonstinebaker/vmlx-swift-lm`
  `llmserverplus/2026-09-upstream-sync` at `8616f2e86f8a`: the pinned
  packing line (`1a0d059`) + `ml-explore/mlx-swift-lm` main through
  2026-09-11 (RotatingKVCache wrap-aware trim #584, cooperative-worker
  fix #611, compiled-decode compile state #589, Gemma 4 VLM softcapping
  #615, LoRA metadata discovery #597) + vMLX PR #8's MLX advance
  re-pointed at official mlx-swift. Distributed/shim targets stay dropped;
  PR #8's batch-execution serialization (`a4dda99`/`1de8e9b`) is
  intentionally not taken — our line's stream ownership is validated by
  `MetalStreamOwnershipTests`.
- LLMServerPlus branch `sync/2026-09-upstream` pins mlx-swift at exact
  revision `ea8a17969` and vMLX at `8616f2e`; keep `traits: []` (the
  reconciliation still declares `FoundationModelsIntegration`). Validated
  with `swift build`, `swiftlint --strict`, `swiftformat --lint`, and
  `Scripts/xcode-mlx.sh test` (302/302 + 10/10 live including
  `MetalStreamOwnershipTests`). Merge to `main` after review; until the
  merge, the dependency bullets above remain the `main` pair, with
  rollback unchanged (`9e80b75d5` / mlx-swift `0.31.6`).
- Non-MLX dependencies were refreshed the same day on `main` (swift-nio
  2.102.0, swift-huggingface 0.10.1, swift-transformers 1.3.4, swift-jinja
  2.5.0, SwiftLintPlugins 0.65.1, SwiftFormat 0.63.0); MCP swift-sdk stays
  at 0.12.1.
