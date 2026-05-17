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
- `swift test` passes with zero failures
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

## Session Summary (May 17, 2026)

### What was done
- **Fixed streaming token-usage logging** for Anthropic, Gemini, and OpenAI endpoints — usage tracking was missing from streaming responses (chunks had `log: nil`)
  - `AnthropicHandler.swift`: track cumulative token counts during streaming, emit in final chunk
  - `GeminiHandler.swift`: new `StreamingUsageTracker` actor, track locally per-turn
  - `OpenAIHandler.swift`: `trackStreamChunk()` accumulates across all formats; `streamDefault()` passes context to stream producer creator
  - `RequestHandler.swift`: captures usage in all three streaming routes
  - Tests added: `AnthropicEndpointIntegrationTests` (streaming), `GeminiEndpointIntegrationTests` (new file with streaming tests)
  - 3 commits: `c98a909a`, `b2794618`, `8ad945bd`
- **All 792 tests pass, zero lint/format violations**
- **Fixed release build**: Release builds now target only arm64
  - Root cause: `Float16` type is unavailable on x86_64 macOS; vmlx-swift-lm's `JANGTQStreamingExperts.swift` uses `bindMemory(to: Float16.self)` which fails on x86_64
  - Fix: `project.yml` — `ARCHS: arm64` in `settings.configs.Release`
  - Fix: `Scripts/xcode-mlx.sh` — `ARCHS=arm64` on xcodebuild command line (necessary for SPM dependency targets which don't inherit project-level ARCHS)
  - Upstream PR at `osaurus-ai/vmlx-swift-lm` PR #6 (replaces Float16 binding with UInt16 bit manipulation)
  - Release build produces thin arm64 binary
- **Deployed release**: Primary server on :5801, test instance on :5802, LLMServerPlusUI.app launched — all responding HTTP 200

### Key findings
- `.xcodeproj` is auto-generated by `xcodegen generate` from `project.yml` — never edit it directly
- Project-level `ARCHS` in `settings.configs.Release` is NOT inherited by auto-generated SPM dependency targets; must also pass `ARCHS=arm64` on xcodebuild command line
- vmlx-swift-lm version: `5.0.0-39e190b` (latest release tag `5.0.0` is old; the critical Float16 usage is in `mlx-swift/Source/MLX/DType.swift:198` — `#if !arch(x86_64)` guards Float16 conformance)
