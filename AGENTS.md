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
- `make test` (`Scripts/swift-test-safe.sh`) passes with zero failures for the default package test suite (cleans up orphaned SwiftPM test helpers on exit; `swift test` runs the same suite directly)
- `Scripts/xcode-mlx.sh test` passes for MLX-backed live package tests when the change touches live local inference (defaults `LLM_MODELS_DIR` to `$HOME/MLXModels`)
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
- Run `make lint` (`swiftlint --strict`, enforcing strict structural & anti-slop rules across all targets) — zero errors required
- Run `make check` (`swiftformat --lint .`) — zero formatting issues required
- Run `make dead-code` (`Scripts/periphery-isolated.sh`) — zero unused findings required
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

> Build prerequisite: the Xcode Metal Toolchain component. If a build fails with "cannot execute tool 'metal' due to missing Metal Toolchain", run `xcodebuild -downloadComponent MetalToolchain` once and confirm with `xcodebuild -showComponent MetalToolchain` (`Status: installed`). On 2026-12-18 the Xcode 27.3 upgrade left it `uninstalled`: every `Scripts/xcode-mlx.sh` build and release archive failed at `CompileMetalFile` for `mlx-swift_Cmlx` (package `swift build`/`swift test` kept working on cached products); the download was 838.9 MB. A new Xcode install does not carry it over.

```bash
swift build                                # Build all targets
make test                                  # Run all tests via Scripts/swift-test-safe.sh
make clean                                 # Remove .build, .build-xcode, .build-periphery (preserves .build-release)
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
Scripts/xcode-mlx.sh test                  # MLX-backed package tests (LLM_MODELS_DIR defaults to $HOME/MLXModels)
Scripts/xcode-mlx.sh test-ui               # noninteractive macOS settings/view tests
Scripts/xcode-mlx.sh test-ui-interactive   # native macOS UI automation (takes desktop focus)
Scripts/xcode-mlx.sh run serve --port 5801 --models-dir /path/to/models --expose
Scripts/xcode-mlx.sh run serve --port 5802 --models-dir /path/to/models  # test instance
```

## Multiple Server Instances

`llmserverplus` is fully stateless between instances — each process binds its own port and reads from a shared config file at startup. To run two instances:

```bash
# Long-running primary (reads ~/.llmserverplus/config.json)
llmserverplus serve --port 5801 --models-dir /path/to/models --expose &

# Ephemeral test instance (isolated config dir)
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest llmserverplus serve --port 5802 &
```

The `status` and `stop` commands always target the port in the loaded config (default 5801). To target a specific instance use curl directly:

```bash
curl -X POST http://127.0.0.1:5802/v1/shutdown
```

**Important: Always shut down test instances when testing is finished.** Test instances consume wired memory, GPU, and disk cache resources. Use `curl -X POST http://127.0.0.1:<PORT>/v1/shutdown` to stop a test instance cleanly. Never `pkill` the production process — use `llmserverplus stop` or `curl -X POST http://127.0.0.1:5801/v1/shutdown`.

**Before `Scripts/xcode-mlx.sh test`:** Stop production on port **5801** (or any server with models loaded). Live `InferenceTests` contend for GPU/Metal with a running instance and can appear hung at 0% CPU. Benchmarks and isolated test servers should use **5802** with a separate config dir.

**Production is managed by the menu bar app.** The app runs the server as its child process, restarts it about 1 s after any exit it did not request (`MenuBarController.handleUnexpectedTermination`), and starts one from its own bundle about 1 s after launch. So `POST /v1/shutdown` alone does not keep production down: on 2026-12-12 the live gate ran with a fresh production instance up (no model loaded), and the wrapper's own relaunch failed with `Address already in use`. To hold production down, quit the app first (`kill -TERM`; an AppleScript quit raises a modal while the server is reachable), then stop the server, and relaunch the app afterwards (`open -a /Applications/LLMServerPlusUI.app`). To deploy: quit the app, stop the server, swap the bundle, launch the new app. Either way, finish by confirming one healthy server on 5801 with the original flags — a health check proves someone is listening, not that your launch succeeded.

## Key findings
- `.xcodeproj` uses the Xcode 27.2 JSON format (`project.xcproj`) — edit it directly, then run `xcprojformatter --update LLMServerPlus.xcodeproj` (full reference: workspace root `AGENTS.md`)
- **App versioning is date-based (2026-11-01):** the `Inject Git Version` build phase stamps `CFBundleShortVersionString` with the commit date (`YYYY-MM-DD`, `git log -1 --format=%cs`) and `CFBundleVersion` with the short hash. `Scripts/release/check_version.sh` and `build_release.sh` enforce the same scheme. The phase writes only when values change (an unconditional write invalidates the incremental CodeSign seal and launchd rejects the app with errno 163). Deploy bundles with `ditto` (not `cp -R`, which breaks the Info.plist seal) and always verify with `codesign --verify --deep --strict`. This is the fleet-wide convention: canon is fleet-docs `docs/app-versioning.md`; sibling projects inherit it from `~/Programming/Swift/AGENTS.md`.
- **Release signing (2026-12-14):** `project.xcproj` carries placeholder
  signing values (`TEAMID`, scrubbed in `574e460`), so
  `Scripts/release/build_release.sh` resolves `CODE_SIGN_IDENTITY`,
  `DEVELOPMENT_TEAM`, and `NOTARIZATION_KEYCHAIN_PROFILE` via
  `Scripts/release/signing_env.sh` (environment, else
  `Xcode/ReleaseSigning.local.xcconfig`, else `~/Config/Local.xcconfig` using
  `RELEASE_CODE_SIGN_IDENTITY`) and passes overrides to `xcodebuild archive`
  with `CODE_SIGN_STYLE=Manual` (SwiftPM package targets default to automatic
  signing and reject a manually specified identity otherwise). Never
  `source` the xcconfig — the unquoted parentheses in an identity name leave
  the variable empty and the archive fails with "An empty code signing
  identity". Both a `Developer ID Application` certificate and the fleet-wide
  `xcode-notarize` `notarytool` keychain profile are installed on this host,
  so `Scripts/release/build_release.sh` Developer ID–signs, notarizes, and
  staples both the DMG and app bundle by default. Run
  `Scripts/release/check_version.sh <app>` against a fresh archive **before**
  any new commit: it compares the plist with `HEAD` and fails once `HEAD`
  moves. When notarizing (`SKIP_NOTARIZE=false`), `spctl --assess` fails
  closed on both the DMG and app bundle. Details: `docs/release-process.md`.
- **Server crashes are silent — check `~/Library/Logs/DiagnosticReports`.** The
  menu bar app restarts the server about 1 s after a crash; a trap leaves no
  application request-log entry (since `b0942b0`, `DetachedServerController`
  appends to `~/.llmserverplus/server.log` instead of truncating on relaunch,
  rotating above 5 MB, creating missing files with mode `0600`). From
  2026-12-20 to 2026-12-26 production trapped ~every 20–60 min (128 reports)
  before anyone noticed. When production looks "fine", count
  `llmserverplus-*.ips` reports first.
- **Streamed HTTP responses must write the head before any body or end part,
  and never a second head while one is open.** NIO's
  `HTTPServerProtocolErrorHandler` enforces this with `precondition`, which
  is a process trap, not an error. Separate `loop.execute` hops for the head
  and the first body race whenever the stream already holds data (the MCP
  SDK yields the first SSE event in the same task that returns `.stream`).
  Write the head and start the forwarder inside one event-loop turn
  (`MCPTransportAdapter.writeStream`), and keep the per-request proxy
  `Server` alive until a streamed response ends (`MCPServiceManager.serve`).
  A 2026-07-28 client's `subscriptions/listen` is a long-lived SSE stream by
  design; closing it cancels the request and stops that server.

## MLX Upstream Follow-Up

**Long-term goal (2026-10-29): migrate entirely to upstream.** The end state
for the local-inference stack is a `Package.swift` that depends only on the
official `ml-explore` projects — `mlx-swift` (vendoring MLX core/Cmlx),
`mlx-swift-lm` (the Swift port of `mlx-lm`), and their transitive deps — with
no fork line at all. The fork is a temporary
vehicle for capabilities upstream has not shipped yet (BatchEngine, prefix
CacheCoordinator, SpecDec/DFlash/DDTree, Flint registration, reasoning spans,
tool-call dialect shims). **On every upstream release, re-audit each kept
divergence and delete it as soon as `mlx-swift-lm` provides the capability
natively** — prove coverage with the fork test suite or a live probe first,
and record the upstream commit that replaced it. Do not accumulate local
reimplementations of upstream features; a divergence that survives two
upstream releases without an open tracking issue is debt. The ordered clean
exits and quarry policy are at the end of this section.

  - **Phase 61 Wave 2 notes (2026-12-31, `ad676bd`):**
    - `MTPSpeculativeTokenIterator` in `mlx-swift-lm` `8382da0` does not pass
      `checkpointsAt` or record `conversation.checkpoints.preamble`, so
      cold-start MTP turns return `nil` from `preambleCache()`; warm MTP turns
      reuse a non-MTP preamble snapshot and `SessionCache` carries MTP turns
      directly.
    - `ModelDiscovery+Validation.swift` synced 20 unique model types (`+12`
      LLM, `+9` VLM, `+3` embedder) with the pinned registries.
  - **Phase 62 note (2027-01-01, fork `e2303977`):**
    - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** bumped `8382da0` →
      **`e2303977`** (`e230397787d82600e814ad1a4694831335eb02e2`): keeps
      `1197c36e` (cherry-pick of `50205335`) and `d11a01b1` (cherry-picked as
      `6ca16cc9` onto `upstream-pr/mtp-prefill-checkpoints`, fixing 2D VLM
      input rank expansion in `MTPSpeculativeTokenIterator`). `0508ea0c`
      (`BatchEngine` single-slot patch) was reverted in `e2303977` after
      same-window A/B showed no measurable speedup. Upstream base stays
      `0566fdf7`; `mlx-swift` stays `0.33.1` and `swift-jinja` `3.4.0`.
      Rollback pair: `8382da0` + `mlx-swift` `0.33.1`.
    - Explicit request-level `draft_strategy: "mtp"` stays eligible for
      `SessionCache` / `PreambleCache` (`routesExplicitDraftDirectly`), and
      `streamPreambleSessionEvents` gates hit telemetry on
      `cachedPromptTokenCount > 0` (`effectivePreambleReuse`) because
      `ChatSession.swift:1895-1903` rebuilds stateful/resumable MTP when
      `PromptCacheSnapshot` lacks `MTPDrafterContinuation`.
      `enablePromptLookup` is exposed as an opt-in setting (default `false`).
  - **Phase 61 Wave 4 note (2026-12-31):**
    - `swift-nio` bumped `2.104.0` → `2.106.1` (`ba59188d`); `mlx-swift`,
      `mlx-swift-lm` (`8382da0`), `swift-sdk` (`1.0.0`), and `swift-jinja`
      (`3.4.0`) pins unchanged.

- **Adopted 2026-12-23 (lane advance to upstream `0566fdf7`, in place; logprob correctness + Pixtral memory):**
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`8382da0`**
    (`8382da063ffba4381138d20a9f63143f1f45e294`) — upstream `0566fdf7`
    (+7 past `4ad90763`: #970 single-image Pixtral/Mistral 3 fused attention,
    #964 reranker validation, #960 trimmable-cache preamble retention, #946
    GLiNER2.5, #966 Nomic BERT position/NTK correctness, #903 pre-processor
    model logprobs, #963 float16 logprob/filtered-sampling normalization)
    merged onto `c1b5586`. Conflict-free. mlx-swift stays `0.33.1` and
    swift-jinja `3.4.0`. Rollback pair: `c1b5586` + mlx-swift `0.33.1`.
  - **Why:** #903 and #963 fix logprob correctness and make filtered
    plain/speculative float16 sampling consistent; #970 removes the quadratic
    single-image Pixtral/Mistral 3 mask and its memory cost. The app does not
    currently enable upstream logprobs or attach persisted preamble caches,
    so those are latent-path improvements, not claims of a current hot-path
    speedup. Nomic v1 embeddings must be recomputed if that family is adopted.
  - **Divergence audit 2026-12-23:** automatic union in `Evaluate.swift` and
    `MTPSpeculativeTokenIteratorTests.swift` retains fork engine controls and
    live-cache support alongside upstream logprob handling. Fork patch stays
    at **69 files, +6884/−56**. No engine-tier or Flint divergence is
    absorbed. Qwen4's direct route, unbounded KV carve-out, and thinking
    guard remain required. Prompt lookup stays dormant (`nil` assertion).
  - Fork gate green on `8382da0`: XCTest **1363** (11 skipped, 0 failures);
    Swift Testing **2214** in 216 suites, 0 unexpected issues; the 2
    MiniCPM5 CDATA items remain `withKnownIssue`. CI-pinned swift-format
    603.0.0 passed. `verify-docs.sh` still fails on the same existing
    DFlash/SpecDec documentation warnings as the previous baseline.
  - App gates green: `swift test` **1368**, live 362 main + 13 integration.
  - **Deployed 2026-12-26 (evening).** The first benchmark attempt was
    contaminated by wired-memory contention with a concurrently running
    engine (`tensorfold`, ~31 GB wired); after stopping it, the uncontended
    rerun passed 30/30 turns including Qwen4, the MTP preset ran healthy,
    and suspicious deltas resolved as byte-identical greedy outputs across
    lanes. Production runs the `2026-12-26` release with the `8382da0`
    lane plus the MCP stream crash fix; rollback DMG
    `LLMServerPlusUI-2026-12-21.dmg` (pair `c1b5586`) and the 12-23
    candidate DMG remain in `.build-release/`. Operational note: with the
    concurrent engine running again, large-model requests can hit the same
    wired-pool wall on any binary — "stalls with zero tokens emitted" is a
    contention symptom first, a code bug second.

- **Adopted 2026-12-21 (lane advance to upstream `4ad90763`, in place; vMLX pin superseded 2026-12-23; Qwen RoPE + prompt lookup):**
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`c1b5586`**
    (`c1b558676ccbd2cbfdd24c1b68fab06ad233cd28`) — upstream `4ad90763`
    (+5 past `dd9d655`: #945 OneJev, #643 bounded prompt lookup, #951
    preamble-cache checkpoints, #958 Qwen2/Qwen3 MoE RoPE scaling, #906 CPU
    Hadamard + Qwen4 configuration validation) merged onto `326c1e2`.
    mlx-swift stays `0.33.1` and swift-jinja `3.4.0`. Rollback pair:
    `326c1e2` + mlx-swift `0.33.1`.
  - **Why:** #958 fixes full RoPE-scaling configuration handling for the
    served Qwen families; #951 fixes attached-preamble checkpoint reuse;
    #643 adds opt-in model-free prompt lookup. Prompt lookup remains dormant
    in this app: `RuntimeConfig.makeParameters` leaves `promptLookup == nil`,
    with a regression assertion in `VMLXBatchingTests`.
  - **Divergence audit 2026-12-21:** three-way union in `Evaluate.swift`,
    `Qwen35.swift`, and `Qwen35ContinuationTests.swift`; the fork patch stays
    at **69 files, +6781/−56**. Upstream still has no BatchEngine /
    CacheCoordinator / SpecDec tier and still does not register `flint`.
    Qwen4's direct route, unbounded KV carve-out, and thinking-template guard
    remain required; #906 does not replace them.
  - Fork gate green on `c1b5586`: XCTest **1360** (11 skipped, 0 failures);
    Swift Testing **2198** in 212 suites, 0 unexpected issues; the 2
    MiniCPM5 CDATA items remain `withKnownIssue`. Pre-commit with CI-pinned
    swift-format 603.0.0 passed. `verify-docs.sh` fails identically on the
    pre-merge baseline due to existing SpecDec documentation warnings.
  - App gates green: `swift test` **1368**, `make lint` 0, `make check` 0,
    `make dead-code` 0. Live gate: 362 main tests + 13
    `LiveInferenceIntegrationTests`, all 7 real `SessionCacheLiveTests`, and
    the real Qwen3.8 MTP sidecar test executed with production held down and
    restored. The DFlash/DDTree live probe remains skipped (no drafter).
  - Benchmark: corrected interleaved 10-model matrices (30/30 turns each)
    followed by fixed-prompt A/B probes; no attributable regression. See
    `docs/benchmark-matrix.md` (2026-12-21).

- **Adopted 2026-12-19 (lane advance to upstream `dd9d655`, in place; Qwen4 MoE #870; pin superseded 2026-12-21):**
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`326c1e2`**
    (`326c1e2d685134e07f810db605d488a72c02148f`) — upstream `dd9d655`
    (+7 past `0828ab0`: #947, **#870 Qwen4 MoE**, #801, #928, #726, #933,
    #929) merged onto `55ccfe2`. Conflict-free. mlx-swift stays `0.33.1` and
    swift-jinja `3.4.0`. Rollback pair: `55ccfe2` + mlx-swift `0.33.1`.
  - **Why:** #870 registers Qwen4 MoE (`qwen4_moe`, VL + MTP drafter + text)
    — the on-disk `mlx-community/Qwen4-35B-A3B-4bit` becomes servable.
    Serving it exposed two app-side issues (both fixed 2026-12-19, see the
    PLAN diagnosis entry): absent `include_reasoning` must not inject
    `enable_thinking: false` into protocols that cannot start from a closed
    span (`thinkingTemplateContext` gates on
    `ReasoningConfig.budgetTransition == nil`), and the wired-limit-tuned KV
    capacity must not reach Qwen4 (`newCache` throws `incompatibleCapacity`;
    `MLXGenerationBackend.isQwen4Model` clears it and routes Qwen4 through
    the direct path because the BatchEngine's packed decode trips a
    `Qwen4ExpAttention` assertion). Exit: fork engine tier learns Qwen4.
  - **Divergence audit 2026-12-19:** conflict-free merge; the fork patch
    keeps its sizes in the overlapping files (`Evaluate.swift` 30,
    `KVCache.swift` 109). Upstream still does not register `flint`, still
    has no batch engine / `CacheCoordinator` / SpecDec tier.
  - Fork gate green on `326c1e2`: XCTest **1355** (11 skipped, 0 failures);
    Swift Testing **2147** in 206 suites, 0 issues; the 2 MiniCPM5 CDATA
    items remain `withKnownIssue` (upstream's documented baseline).
  - Live gates green: package `swift test` 1358, live
    `Scripts/xcode-mlx.sh test` 1354/0 on real models with production held
    down and restored.

- **Adopted 2026-12-18 (lane advance to upstream `0828ab0`, in place; vMLX pin superseded 2026-12-19):**
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`55ccfe2`**
    (`55ccfe2d9db63a396a89fceffc5627f979d26957`) — upstream `0828ab0`
    (+18 past `191bdfa`: #749, #916, #920, #937, #936, #805, #930, #925,
    #924, #888, #923, #921, #926, #918, #938, #806, #908, #856) merged onto
    `7e0732e`. mlx-swift stays `0.33.1` and swift-jinja `3.4.0`, so the lane
    advanced in place by a merge commit (never rebased or force-pushed).
    Rollback pair: `7e0732e` + mlx-swift `0.33.1`.
  - **Why:** #937 keeps greedy MTP verification batched when a request
    carries repetition, presence, or frequency penalties — the app forwards
    all three (`MLXGenerationBackend+Generation.swift`), so a temperature-0
    request with a penalty on Qwen3.8 + MTP sidecar no longer falls back to
    the per-row verify. #856 adds opt-in multi-process pipeline parallelism
    (not used here) but reworks shared load and generation plumbing.
    #921 re-types config decode failures as
    `ModelFactoryError.invalidConfiguration` (checked in `NemotronH.swift`,
    the one served family it touches: two existing throws, no new check).
    #930 follows local `$defs` when typing tool-call arguments (Inkling 2
    path). #920 resamples Inkling 2 images from the origin. #923 is
    telemetry only; #908 fixes `ChunkedKVCache`, which only a loaded
    prompt-cache snapshot produces and this app saves none.
  - **Conflict:** `Libraries/MLXLLM/Models/Qwen3.swift` (fork hidden-state
    capture vs #856's pipeline-aware forward). Resolved as a union:
    `forward(_:cache:gather:communicate:)` keeps upstream's signature and
    delegates to the fork's `callAsFunctionCapturing`, which gained
    `gather`/`communicate` parameters. A pipeline stage combined with
    capture is not a case the lane needs.
  - **Divergence audit 2026-12-18:** the fork's patch against upstream is
    the same 69 files (+6781/−56, was +6777/−56; the four lines are the
    conflict resolution). Upstream still does not register `flint`, still
    has no batch engine / `CacheCoordinator` / SpecDec tier. Nothing
    absorbed, nothing deleted.
  - Fork gate green on `55ccfe2`: XCTest 1292 (11 skips, 0 failures);
    Swift Testing 2121 in 203 suites, 0 issues; the 2 MiniCPM5 CDATA items
    remain `withKnownIssue` (upstream's documented baseline).
  - Live gates green: `Scripts/xcode-mlx.sh test` 1354 tests, 0 failures
    (the 4 release-bundle tests skip without an archive); all
    `SessionCacheLiveTests` ran on real models and the MTP sidecar
    integration test passed. Production was held down for the gate by
    quitting the menu bar app first — 5801 was free for the whole run.
    **Set these or tests silently skip:**
    `LLM_MODELS_DIR`, `LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH`
    (`Qwen3.8-27B-4bit`), `LLMSERVERPLUS_TEST_SESSION_MODEL_PATH` (default
    names Bonsai-2-9B), `LLMSERVERPLUS_TEST_MTP_TARGET_MODEL_PATH` +
    `LLMSERVERPLUS_TEST_MTP_DRAFTER_PATH` (`Qwen3.8-27B-4bit` +
    `Qwen3.8-27B-MTP-4bit`). The DFlash/DDTree live probe still skips — no
    drafter on disk. Package `swift test` 1354, `swift build` 0 errors,
    swiftlint 0, swiftformat 0, periphery 0 findings.
  - **Release:** notarized archive `2026-12-18` (`6ad3989`) —
    `Scripts/release/build_release.sh` with no flag, notary submission
    `dbe3b531-7258-461e-82bc-29fa6a67cbbc` Accepted, DMG and app stapled,
    `check_version.sh` green against the archive before any later commit.
    Results in `docs/benchmark-matrix.md` (2026-12-18).

- **Adopted 2026-12-12 (lane advance to upstream `191bdfa`, in place; vMLX pin superseded 2026-12-18):**
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`7e0732e`**
    (`7e0732ee6fcc0326d04adc24e81407e709f424b3`) — upstream `191bdfa`
    (+10 past `ca540ca`: #873, #826, #898, #900, #904, #917, #912, #905,
    #895, #899) merged onto `76c2449` with no conflicts. mlx-swift stays
    `0.33.1` and swift-jinja `3.4.0`, so no lane was cut: **while the
    mlx-swift pin holds, the lane advances in place by merge commits**
    (never rebased or force-pushed); cut and name a new lane only when the
    mlx-swift pin moves. Rollback pair: `76c2449` + mlx-swift `0.33.1`.
  - **Why:** #895 fixes Inkling 2 input and prefill memory (a production
    model — text prompts are now embedded one chunk at a time, and
    `Qwen2VLMessageGenerator` passes `reasoning_content` so Inkling 2 keeps
    its reasoning after a tool call) and #904 fixes KV cache rewind (a
    restore after decoding past a rotating window could attend evicted
    rows). #904 also counts cache memory in full — Qwen4Exp indexer keys,
    convolution and checkpoint-copy rollback windows — so reported cache
    memory rises and `maxTokens(fittingIn:)` turns more conservative. #899
    adds opt-in adaptive MTP block sizing (`MTPBlockSizing.adaptive`;
    `.fixed` remains the default; at nonzero temperature a seed no longer
    reproduces output under `.adaptive`). #912 adds the `granite_docling`
    VLM — the only registry change.
  - **Divergence audit 2026-12-12:** the fork's patch against upstream is
    identical before and after (69 files, +6777/−56). Upstream still does
    not register `flint`, still has no batch engine / `CacheCoordinator` /
    SpecDec tier. Nothing absorbed, nothing deleted. In `KVCache.swift` the
    fork's `RotatingKVCache` changes are visibility-only plus the read-only
    `temporallyOrderedKV()`, outside the code #904 touched.
  - Fork gate green on `7e0732e`: XCTest 1282 (10 skips, 0 failures) + 9
    macros tests; Swift Testing 2288, 0 issues; the 2 MiniCPM5 CDATA items
    remain `withKnownIssue` (upstream's documented baseline).
  - Live gates green: `Scripts/xcode-mlx.sh test` 1341 tests, 0 failures;
    all 7 `SessionCacheLiveTests` ran on real models and the MTP probe ran
    with the real drafter (production was up but held no model during the
    gate — see "Multiple Server Instances"). **Set these or tests silently
    skip:**
    `LLM_MODELS_DIR`, `LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH`
    (`Qwen3.8-27B-4bit`), `LLMSERVERPLUS_TEST_SESSION_MODEL_PATH` (default
    names the removed Phi-4-mini; Bonsai-2-9B works),
    `LLMSERVERPLUS_TEST_MTP_TARGET_MODEL_PATH` +
    `LLMSERVERPLUS_TEST_MTP_DRAFTER_PATH` (`Qwen3.8-27B-4bit` +
    `Qwen3.8-27B-MTP-4bit`). The DFlash/DDTree live probe still skips — no
    drafter on disk. Package `swift test` 1341, `swift build` 0 errors and
    the same 15 pre-existing warnings, swiftlint 0, swiftformat 0, periphery
    89 unchanged. Results in `docs/benchmark-matrix.md` (2026-12-12): no
    attributable decode regression, and the same binary with byte-identical
    output ranged 29.6–41.9 tok/s between passes. On this host, interleave
    old/new runs and confirm a suspected decode delta with a greedy
    fixed-prompt probe before blaming a pin.
- **Adopted 2026-12-09 (lane advance to upstream `ca540ca`; vMLX pin superseded 2026-12-12):**
  - MLX-Swift `ml-explore/mlx-swift` pinned at exact revision
    `4838dd67987ffb10bfa75005cdf5f8766171d3e8` — the **`0.33.1` tag**
    (2026-12-07). Required by upstream lm #887 (file-backed tables matched
    by `MLXArray.updateCount`, mlx-swift #535). Vendors mlx v0.32.5 (#532,
    includes mlx#4721 unaligned reads), `checkpoint()` (#529), asMTLBuffer
    zero-size fix (#522), bfloat16 scalars (#534). **The `JACCL` trait
    (#517) is now in a tag and is opt-in in lm (#891): the app declares its
    direct mlx-swift dependency with `traits: []` to drop the
    Thunderbolt-5 RDMA backend** — verified the built binary carries only
    the 3 no-op stub entry points and zero RDMA strings (the old binary had
    109 jaccl symbols / 23 RDMA strings). `0.33.0` declared no traits, so
    `traits: []` was the SwiftPM fatalError on the old pin; legal now.
    Two-step resolve when moving this pin: drop the `traits:` line,
    `swift package resolve` to re-checkout `0.33.1`, restore the line,
    resolve again — otherwise SwiftPM checks the trait line against the
    stale `0.33.0` checkout and fails with "declares no traits". Xcode's
    `.build-xcode/SourcePackages` cache needs the same two-step.
  - vMLX lane **`llmserverplus/mlx-swift-0.33.1`** at **`76c2449`**
    (local merge of upstream `ca540ca` onto the old `ca5ea68`; conflicts
    only `Qwen3.swift`, `Qwen35.swift`, `Package.swift` — unioned fork
    capture/stash helpers with upstream `inputOnlyEmbeddings`). Old lane
    `llmserverplus/mlx-swift-0.33.0` (`ca5ea68`) tagged
    `archive/llmserverplus-mlx-swift-0.33.0` and deleted; rollback pair =
    `ca5ea68` + mlx-swift `0.33.0` (`7ede4fd`). Fork gate green on
    `76c2449`: XCTest 1283 + Swift Testing 2206, **0 failures** (2 known
    MiniCPM5 CDATA issues, upstream's documented baseline).
  - **Divergence audit 2026-12-09:** none of the 13 upstream commits
    (batches `d7b2cfc` + `ca540ca`) or mlx-swift `0.33.1` absorbs a kept
    fork divergence. Upstream still does not register `flint`
    (`FlintModelRegistration.swift` stays), has no sized recurrent-cache
    init or batch engine (BatchEngine/CacheCoordinator/SpecDec tier
    stays), and still ships `compile(inputs:outputs:)` without
    `@Sendable` (the `BatchCompile` `@unchecked Sendable` bridges stay).
  - **swift-jinja `3.4.0`** (was `3.2.1`; floor `from: 3.4.0`). Prompt-render
    diff across all 15 production model dirs × 10 scenarios: the 140 renders
    that worked on 3.2.1 are unchanged (90 byte-identical, 50 identical after
    JSON-key normalization), and Qwen4's `chat_template.jinja` now renders
    (failed on 3.2.1 with "Expected identifier but found call"). Verified
    against Python Jinja2 as reference. Note `.automatic` file-backed
    embeddings stay `.resident` for every current model (checkpoint smaller
    than the GPU working set); forced-`.backed` probe under a 32 GB wired
    limit confirmed mapped tables are NOT wired whole (715 MB backed, 2.8 MB
    paged after a generation), so no `.resident` workaround is needed.
  - Live gates green: `Scripts/xcode-mlx.sh test` 383 tests/48 suites + 13
    live-inference tests, 0 failures (needs `LLM_MODELS_DIR` and
    `LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH` set to real paths or the
    session suites silently skip). New live test
    `SessionCacheLiveTests.cancelledPrefillKeepsCarriedSessionUsable`
    covers #875: cancelling a carried turn discards it and the next turn
    rebuilds with `cached == 0` (no reuse of the partial transcript).
    Package `swift test` 383/48, swiftlint 0, swiftformat 0, periphery
    clean. Benchmark 24/24 turns 0 failures, no decode regression vs
    v0.9.10 (`results/2026-12-09-mlx0331-matrix-c1-c1`). Pre-existing
    limitation (not from this bump): HTTP disconnect does not cancel the
    backend's shared model-load task — the new upstream load-cancellation
    (#883) fires on `unloadModel`/`unloadAllModels(except:)` cancelling
    `loadingTasks`, not on client disconnect.

The previous local inference dependencies were:

- MLX-Swift: official `ml-explore/mlx-swift` pinned at exact revision
  `19601207e9a0de51e03ee6ec0c3c5f3784275075` — the **`0.32.3` tag**
  (2026-09-30). `0.32.2` is the previous pin; `0.32.3` adds the MLXLogger
  fix (#493) and is the floor required by vMLX upstream `390c5fd`.
  **Adopted 2026-10-30 (Phase 56): `0.33.0` (`7ede4fd`, 2026-10-27)**
  — vendored MLX v0.32.4 (#508), `@Sendable` compile/vmap (#469/#481,
  which deleted mlx-swift-lm's 405-line `CompileOverloads` shim in #720),
  concurrent safetensors loading (#462). Note: the `JACCL` package trait
  (#517, a ~1 MB opt-out for the Thunderbolt-5 RDMA backend that #502
  compiled in) landed **after** the 0.33.0 tag — `0.33.0` declares no
  traits, so `traits: []` on this pin is the SwiftPM fatalError (same
  trap as the vMLX line below). Re-evaluate the opt-out at the next pin
  advance past 0.33.0.
- vMLX: `vernonstinebaker/mlx-swift-lm` (2026-12-19: the dependency moved
  from the detached `vernonstinebaker/vmlx-swift-lm` fork — its parent
  network died with the osaurus repo — to a true fork of
  `ml-explore/mlx-swift-lm`; Package.swift identity `vmlx-swift-lm` →
  `mlx-swift-lm`)
  `ca5ea68b05d58425a5e2f441a812718c375425cf` on pin-lane branch
  **`llmserverplus/mlx-swift-0.33.0`** (advanced 2026-12-05; history:
  `b626ef60` = upstream `c8dabc6` merge 2026-11-06, `a23dac4` =
  `splitAlongBatch` stacked-state fix, `1e4bd74` = upstream `4ab2679` LFM
  merge 2026-11-07, `5540eea` = upstream `ca661dc` (+17) merge 2026-11-14 —
  Prism Hadamard absorbed upstream via #630, local port deleted,
  `bab1d99` = upstream `6759555` (+6) merge 2026-11-21 — **#772 the first
  continuous-batching PR merged** (per-row grouped-query mask for Gemma 2;
  stack #773/#775/#776/#777 still open, so exit (1) is not yet triggered),
  #812 Qwen undeclared-tool rejections keep every argument + name (sharpens
  the Phase 57 rejection channel), #716 restore a prompt checkpoint when
  the cache cannot trim back, #809 DiffusionGemma chunked prompts +
  cross-turn cache reuse, #813 Gemma-4 bidirectional image attention on a
  warm KV cache, #817 Idefics3 input validation,
  `8432b90` = upstream `026d599` (+6) merge 2026-11-27 — **#773 second
  continuous-batching PR** (per-row rotary positions + attention scaling;
  #775/#776/#777/#785 still open, exit (1) still not triggered), #835 fused
  single-pass `SignedBlockHadamard` rotation (author-measured ~15% prefill
  on M6; A/B on our M4 Pro showed no measurable delta —
  `results/2026-11-27-v0.9.5-bonsai-prefill-probe.txt`), #727
  rotating-cache rewind reserve,
  #822/#829/#830 mlx-lm parity fixes,
  `ecd7883` = upstream `c0f3a9f` (+12) merge 2026-12-01 — **#821 Inkling 2
  Mini and Small merged** (`inkling2_loop`: looped text stack + fused Metal
  kernels + adapter-framed tool protocol; makes the on-disk
  `Inkling-2-Mini-4bit` servable), #845 system-segment preamble checkpoint
  (new conversations resume after the system prompt), #840 Qwen3.5 MTP
  verification compiled like single-token decode, #834 KV capacity trim to
  a prompt checkpoint, #842 Onyx rejection parity, #832/#839/#848/#844/
  #810/#838 parity+plumbing, #789 Ricursive Ripple-65B (awareness only —
  exceeds the 32 GB wired budget),
  `16c7d0d` = lane fixups on top (see the fork commits below —
  `.inkling` closingStopStrings, #834 preamble restore, BatchArraysCache
  slot sizing), `94f64b8` = rotating-composite decode fix (Inkling
  long-context loops; `BatchCacheList.isBatchRepresentable`) + regression
  test,
  `e2831fc` = upstream `d8b2841` (+8) merge 2026-12-02 — #818
  Qwen3.8-Flash-Next (`qwen4_exp`), #851 settle the KV cache state every
  256 decode steps, #846 LFM2.5-24B-A2B reasoning semantics, #704
  quantized-KV token-0 start, #847/#852/#676/#848; conflict unions in
  `Qwen35.swift` (upstream `lengths:` + fork `stash:`) and `Qwen3.swift`
  (fork capture helper + upstream per-layer-type masks). **The #834
  preamble divergence was deleted this merge — upstream #848 (`3d8891a`)
  restored `Checkpoints.copy`'s preamble slot**,
  `3506454` = explicit revert of upstream #704 (2026-12-02; **dropped
  2026-12-05** — #858's `KVCacheStart` supersedes it, see `0287d9b`),
  `0287d9b` = upstream `0570424` (+7) merge 2026-12-04 — #825 spec
  sampling, #854/#863 compiled swiGLU, #858 `KVCacheStart` (drops the
  #704 exclusion; tests green), #837 drafters self-register, #717
  TurboQuant prefill, #827 VLM KV reuse, #864/#867/#853; unions in
  Qwen35/Qwen3 (fork stash/capture + upstream lengths/kvCacheStart);
  stacked-state helpers restored after a take-theirs wipe; Mamba2
  vestigial `throws` dropped,
  `ca5ea68` = upstream `d8d2de2` (+7) merge 2026-12-05 — **#843 async
  tool calling** (`ToolDispatchOptions`: whenWritten/concurrent/
  prefillResult; unioned with our `authorization` field), #707
  reasoning-span recovery (overlaps our unsubmitted PR2 — re-diff before
  submitting), #868 Inkling drafter self-registers, #861 MTP chunked
  prefill, #713 reversible session-cache eviction, #794 GPT-OSS
  quantized-KV sinks, #665 Qwen3-VL embeddings; previous pin `94f64b8`),
  paired with mlx-swift **0.33.0** (`7ede4fd`). The `4ab2679` merge base
  (2026-11-06) brought — everything from the previous merge bases
  `f5b0677` and `c8dabc6` (reasoning streaming #563, absolute-cache-offset
  masks #728, quantized-KV prefill #703, Nemotron 3.5 #712, Qwen 3.5
  geometry #737, #581 resumable Qwen MTP in ChatSession, #641 ChatSession
  cache forking, #644 reused-prefix reporting, #700 text-only mask drop
  (absorbs the Qwen3VL delta), #715/#732 guided generation with vendored
  `MLXCXGrammar`
  (xgrammar), #740 MLXFast gated-delta kernel, #747 pinned-prefix masks,
  #746 tensor-buffer memory, #637 miniCPM5 tool parser, #754 Nemotron-H
  Mamba dtype — and the fork's `closingStopStrings` extended for
  `miniCPM5`. (The `5540eea` and `bab1d99` merges were conflict-free.)
  Plus the RecursiveSI `flint` runtime (`model_type: flint`,
  group-64 affine int4 +
  int8 embeddings, learned attention sinks). Upstream still does **not**
  register `flint` in `LLMTypeRegistry.shared`, so
  `Sources/Inference/FlintModelRegistration.swift` remains the app-side
  shim; delete that file and its `loadContainerForURL` call once upstream
  registers it. Kept divergences, all with exit conditions: **engine
  tier** — BatchEngine, CacheCoordinator, SpecDec/DFlash/DDTree (exit is
  upstream shipping continuous batching + block speculation; not
  upstreamable file-by-file); **PR candidates** —
  `ToolCallFormat.closingStopStrings` + the Phase 53 reasoning-span
  capture (closed locally 2026-11-07 — scanner fix verified live on both
  routes; upstream PR branches prepared 2026-11-20 on the fork —
  `upstream-pr/closing-stop-strings` (`ab6dca8`) and the stacked
  `upstream-pr/reasoning-span-doctrine` (`1736d62`) — awaiting the user's
  submission: upstream AGENTS.md forbids agents from opening PRs on the
  user's behalf; **Inkling engine accomodation** — `BatchArraysCache` is now sized by
  `stateSlotCount` and `MambaCache.init(size:)` is variadic (the inherited
  size-2 init trapped index-out-of-range for Inkling's 5-slot conv-state
  caches, lane `4047031`/`16c7d0d`); and `BatchCacheList.isBatchRepresentable`
  refuses rotating caches inside composites, routing those slots through
  per-slot decode (the batch view wrapped Inkling's 1024-token sliding
  window as a plain `BatchKVCache`, looping past the window — found
  2026-12-01 via an LLMChat report, fixed `ae7b7d0`, test `94f64b8`);
  a batched `BatchRotatingKVCache` would restore B>1 batching and is the
  exit for the serialization half; exit for all of it: upstream's own batch
  engine, if it ever arrives; the Qwen3VL
  text-only mask drop was **absorbed by upstream #700**, merged
  2026-10-15 — lane `fdb6440` reverted the local patch); **temp shims** —
  the `BatchCompile` `@unchecked Sendable` bridges (until upstream
  `@Sendable`s the Updatable-inputs compile overload). Absorbed and
  deleted: `Generation.reasoning` (#563), the Nemotron
  `layers_block_type` fix (#712, upstream is a superset), the
  `TextOnlyContinuationStateReplayable` marker (2026-10-30 — #728's
  absolute-offset masks subsume it; the hard-asserted live Qwen session
  probe passes without it), the #834 preamble-copy carriage
  (2026-12-02 — upstream #848 `3d8891a` restored `preamble` in
  `Checkpoints.copy(from:to:)`; the merge resolved to upstream's identical
  line and the divergence note was deleted), and the #704 exclusion
  (2026-12-05 — upstream #858's `KVCacheStart` superseded the broken
  token-0 mechanism; both previously-failing `Qwen3PrefillLogitsTests`
  pass on the merged tree). Native Qwen 3.8
  MTP remains the supported speculative path; DFlash 2 remains
  requestable via `draft_strategy: dflash2`. Fork gate:
  `xcodebuild test -scheme mlx-swift-lm-Package -destination 'platform=macOS' -skipPackagePluginValidation`
  — 1236 tests, **0 failures** as of `ca5ea68` (2026-12-05; plus 1683
  Swift Testing tests, only the known TF32 flake class, passing in
  isolation; the last known
  baseline failure,
  `BatchRuntimeTests.continuationStateStacksAlongBatch`, was fixed 2026-11-07,
  fork `a23dac4`: `splitAlongBatch` collected only batch-of-1 rows and split
  every stacked state to nil). **Do not pin fork `main` / vMLX HEAD.**
- swift-jinja: floor raised `2.4.2` → **`3.0.0`** (resolved `3.2.1`,
  2026-12-01) — #85 accepts `separators`/`sort_keys` in `tojson`, which
  Inkling's chat template needs; the 2.x filter rejected them
  ("Unexpected keyword argument 'separators'"). swift-transformers'
  `from: 2.4.2` intersects fine at 3.x.
- **Branch hygiene (2026-10-30 cleanup).** The fork carries exactly two
  branches: `main` (the osaurus-era default, never pinned) and the current
  pin lane — plus the two `upstream-pr/*` branches noted above, pending the
  user's submission; delete them once upstream rules on those PRs to
  restore the two-branch shape. Every historical sync/lane/feature branch
  was tagged under
  `archive/*` and deleted — the rollback pair commit `9e80b75d5` is
  preserved at `archive/llmserverplus-2026-08-17-upstream-sync` (rollback:
  that commit + mlx-swift `0.31.6`). The app repo carries only `main`;
  stale worktrees are removed except `llmserverplus-stream-repro` (retained
  — it has uncommitted work). **Never delete or force-push the current pin
  lane or any `archive/*` tag.** When a new lane is cut, tag the old lane
  `archive/llmserverplus-mlx-swift-<old>` before deleting it and keep the
  two-branch shape.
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

## Upstream Watch

The 06:00/18:00 automation (`automation-8ecac6fc`, "Daily upstream watch…
06:00 and 18:00") is **best-effort only**: it fires only while the ZCode app
is running and the host is awake, and missed fires are never replayed (it
went unfired Nov 17–24, 2026, through multiple reschedules). **At the start
of any session that touches this repo, if PLAN.md has no
`### <today> — upstream watch` entry, run the watch check before other
work**: fetch `lmupstream`/`upstream`, compare against the newest recorded
baseline, check the watched-PR list, and record per the automation prompt's
steps 4–6. The automation prompt is the source of truth for the watch list
and baselines.

## Skills

Apple-published agent skills are installed in `~/.agents/skills/` (exported from Xcode 27 with `xcrun agent skills export`) and are auto-discovered by OpenCode. Load the relevant skill before working in its area — do not rely on training memory for these topics.

- **`swiftui-whats-new-27`** — SDK 27 SwiftUI changes. **Read before fixing any SwiftUI compile error after an SDK bump** — `@State` became a macro and the obvious fix is wrong (`references/state-macro.md`). Also `reorderable()` drag-to-reorder, `swipeActions()` outside `List`, toolbar overflow/visibility, `sheet(item:)` dialogs, `AsyncImage` caching.
- **`swiftui-specialist`** — Idiomatic SwiftUI — dataflow, `@Observable` invalidation, Environment/`@Entry`, animation, `ForEach`/`List` row identity, localization, soft-deprecated APIs.
- **`device-interaction`** — Verify UI on device or simulator — screenshots, UI hierarchy, touch interactions. Use when asked to confirm a UI change actually works.
- **`modernize-tests`** — Modernize tests — migrate XCTest to Swift Testing and adopt current patterns (`@Suite`, `@Test`, `#expect`).
- **`audit-xcode-security-settings`** — Audit and enable Xcode security build settings — compiler warnings, static analyzer checkers, Enhanced Security (pointer authentication, memory tagging, typed allocators, checked pointer arithmetic).
- **`llmchat-mac-settings-ui`** — macOS settings-window and detail-screen design system — sidebar, glass surfaces, uppercase section labels, stat cards, swipe-edit rows.
