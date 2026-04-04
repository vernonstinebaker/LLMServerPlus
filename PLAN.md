# LLMServerPlus Improvement Plan

> Revised against the current codebase, `OPTIMIZE.md`, `AGENT1-ASSESSMENT.md`, and `AGENT2-ASSESSMENT.md` on 2026-04-04.  
> Corrections to items 1.1 and 1.2 applied 2026-04-04 after fresh independent code review.  
> This plan is for repository changes only. It intentionally excludes large MLX-internal rewrites and marks them as research/deferred work.

## Status

The previous `PLAN.md` had drifted.

- It referenced a missing `AUDIT.md`.
- It referenced `OPTOMIZE.md`, but the repo contains `OPTIMIZE.md`.
- It still listed a number of items that are already implemented in the current tree.
- It included several optimization tasks that both assessments identified as upstream MLX/MLXLMCommon concerns rather than safe app-layer work.

This revised plan keeps only work that is still pending, validated, and worth doing in this repo.

## Already Done

These should not be scheduled as new work unless we discover regressions.

- `CLICommandRunner` management requests already use async `URLSession` calls and `GET /health` for status.
- `KVCacheStore.defaultCacheDirectory()` already has a safe fallback to `temporaryDirectory`.
- `ProvidersHandler.handleDelete` and `MCPServersHandler.handleDelete` already propagate mutation failures instead of always returning 204.
- `MenuBarViewModel.clearLog()` already preserves in-memory log data unless the DELETE succeeds.
- `MenuBarViewModel.fetchLog()` already logs failures instead of silently swallowing them.
- MCP stdio startup failures are already logged in `CLICommandRunner`.
- Detached log-directory creation failures are already logged in `DetachedServerController`.
- `SettingsPatchDTO` already lives in `Sources/LLMServerModels/SettingsPatchDTO.swift`.
- `NullMCPService` already lives in `Sources/ServerCore/NullMCPService.swift`.
- `EnvEntry` and `KeyValueRow` already have dedicated files.
- Shared provider utilities already exist: `URLSession+Pooled.swift`, `SSELineParser.swift`, `AnthropicFormatMapper.swift`, `GeminiFormatMapper.swift`.
- Provider creation is already registry-based via `Sources/LLMServerPlus/ProviderFactory.swift`.
- `relayEnabled` is already gone from source.
- `MenuBarViewModelError.launchTimedOut` is already gone.
- `MenuBarViewModel.discoveredModels`, `MenuBarViewModel.isRunning`, `CLICommandRunner.isDetachedServerRunning()`, and `CLICommandRunner.startServer(config:)` are already gone.
- Local model service and lister reloading for `modelsDirectory` changes are already wired through `LLMServer` factories.

## Phase 1: Correctness And Telemetry

These are the highest-value pending items because they affect correctness, operator visibility, or currently misleading behavior.

### 1.1 Fix local queue telemetry wiring

- Files: `Sources/Inference/MLXService.swift`, `Sources/ServerCore/ModelServiceRouter.swift`
- Validated issues (two separate bugs — both must be fixed):
  1. `MLXService` exposes `pendingQueueDepth() async -> Int` (line 263) but never overrides the `ModelService` protocol's `queueDepth() async -> Int`. The protocol default returns `0`, so `MLXService.queueDepth()` always reports zero.
  2. `ModelServiceRouter` conforms to `ModelService` but does not implement `queueDepth()` or `activeSlotCount()` — both fall back to the protocol default of `0`. Since `OpenAIHandler` uses `ModelServiceRouter` in production, **both `X-Queue-Depth` and `X-Active-Slots` headers always emit `0`** regardless of actual runtime state.
- Change:
  1. Add an explicit `queueDepth()` override in `MLXService` that forwards to `runtime.pendingQueueDepth()`.
  2. Add explicit `queueDepth()` and `activeSlotCount()` overrides in `ModelServiceRouter` that delegate to `localService` (return `0` for remote-provider-routed requests where the local runtime is idle, which is the honest answer).
- Why: without both fixes, backpressure headers are always `0` and useless.

### 1.2 Extend queue/backpressure reporting consistently

- Files: `Sources/ServerCore/OpenAIHandler.swift`, `Sources/ServerCore/AnthropicHandler.swift`, `Sources/ServerCore/GeminiHandler.swift`, `Sources/ServerCore/RequestHandler.swift`, `Sources/Inference/ModelRuntime.swift`, `Sources/LLMServerModels/ModelService.swift` as needed
- Current state:
  - `OpenAIHandler` already emits `X-Queue-Depth`, `X-Active-Slots`, and `Retry-After`.
  - `AnthropicHandler` and `GeminiHandler` do not emit any backpressure headers.
  - There is no queue status endpoint.
- Implementation constraints that must be addressed:
  1. `AnthropicHandler.handleMessages()` and `GeminiHandler.handleGenerateContent()` currently return `(HTTPResponseStatus, String)` for non-streaming responses. Adding response headers requires changing the return type to `(HTTPResponseStatus, String, [(String, String)])` and updating all call sites in `RequestHandler.swift`.
  2. `X-Queue-Max` and `X-Max-Slots` require `maxQueueDepth` and `maxConcurrentSlots` to be surfaced from `ModelRuntime`. These are currently private and not in any protocol. A new accessor or protocol method must be added.
- Change:
  1. Extend `ModelService` (or add a separate protocol) with accessors for queue capacity and slot capacity.
  2. Implement those accessors in `MLXService` and `ModelServiceRouter`.
  3. Change the non-streaming return type in `AnthropicHandler` and `GeminiHandler` to carry headers; update `RequestHandler.swift` call sites.
  4. Emit `X-Queue-Depth`, `X-Active-Slots`, `X-Queue-Max`, `X-Max-Slots`, and `Retry-After` in all three handlers.
  5. Add a queue status endpoint returning queue depth, queue capacity, active slots, and slot capacity.
  6. Only add estimated-wait values if they can be derived honestly; do not invent unstable heuristics without measurement.
- Why: this is low-risk and operationally useful, but requires coordinated type changes across multiple files.

### 1.3 Make SSE encoding failures visible to callers

- Files: `Sources/ServerCore/SSEStream.swift`, `Sources/ServerCore/AnthropicHandler.swift`, `Sources/ServerCore/GeminiHandler.swift`, any other SSE writers
- Validated issue: `SSEStream.writeChunk<T: Encodable>` logs encoding failure and returns early, but callers cannot detect the failure and close the stream cleanly.
- Change:
  1. Make generic SSE encoding report failure to the caller, either as a return value or throwing API.
  2. Update handlers to terminate streams explicitly when encoding fails.
- Why: silent chunk drops can produce malformed or hanging streams.

### 1.4 Decide and document queue telemetry semantics for provider-routed requests

- Files: `Sources/ServerCore/OpenAIHandler.swift`, `Sources/ServerCore/ModelServiceRouter.swift`, `API.md`
- Change:
  1. Clarify whether queue headers should represent only local MLX runtime state or overall service state when the target model resolves to a remote provider.
  2. Document the chosen semantics in `API.md`.
- Why: remote providers do not share the local runtime queue, so mixed semantics can mislead clients.

## Phase 2: Handler And API Cleanup

These items are still pending and reduce ambiguity or stub behavior in public endpoints.

### 2.1 Keep provider health endpoints and strengthen them

- Files: `Sources/ServerCore/ProvidersHandler.swift`, related tests, `API.md`
- Current state: provider health probing is no longer a hardcoded stub; `ProvidersHandler` performs a basic async probe against provider model-list endpoints.
- Remaining work:
  1. Decide whether current probe behavior is sufficient for the public API.
  2. If not, improve it with clearer error semantics and optionally latency/status detail.
  3. Update tests and `API.md` to match actual behavior.
- Why: endpoint behavior should be deliberate, not incidental.

### 2.2 Keep `/models/health` aligned with validated local-model semantics

- Files: `Sources/ServerCore/ModelsHandler.swift`, `Tests/ServerCoreTests/ModelsHealthHandlerTests.swift`, `API.md`
- Current state: `ModelsHandler.handleHealth()` already delegates to `handleLocalHealth()`, which counts validated local models via `localLister()` when the directory is accessible.
- Remaining work:
  1. Make that semantics explicit in docs and tests.
  2. Rename/reword tests that still imply raw subdirectory counting.
- Why: this endpoint should reflect actual serving capability, not folder count.

### 2.3 Re-evaluate `ModelInfo.Format`

- File: `Sources/LLMServerModels/ModelInfo.swift`
- Current state: single-case enum with `.safetensors` only.
- Change: decide whether to keep it as future-proof API surface or collapse it to a simpler shape.
- Recommendation: keep it for now unless a larger model-metadata redesign happens.

## Phase 3: Inference-Facing Improvements We Actually Own

These are the optimization-derived items that are both repo-local and still worthwhile.

### 3.1 Extend existing prefix-cache retention and configurability

- Files: `Sources/Inference/KVCacheStore.swift`, `Sources/LLMServerModels/ServerConfig.swift`, bootstrap wiring
- Current state:
  - Prefix cache reuse already exists.
  - Prefix caches are currently pruned to 2 entries per model.
- Change:
  1. Replace the hardcoded per-model prefix-cache limit with a configurable value.
  2. Thread that value from `ServerConfig` into the cache store or owning backend.
  3. Add tests for retention behavior.
- Why: this is the safest way to improve prompt-cache utility without inventing a second cache architecture.

### 3.2 Add prefix-cache observability before deeper cache work

- Files: likely `Sources/Inference/MLXGenerationBackend.swift`, `Sources/Inference/KVCacheStore.swift`, request logging / diagnostics surfaces if appropriate
- Change:
  1. Add internal metrics or logs for prefix-cache hits, misses, warmups, and invalidations.
  2. Only after this data exists, decide whether more complex longest-prefix matching is justified.
- Why: both assessments concluded that `OPTIMIZE.md` underestimates what is already implemented; measurement should precede more complexity.

### 3.3 Add loop/repetition detection only with internal finish plumbing

- Files: `Sources/Inference/StreamAccumulator.swift`, `Sources/Inference/GenerationTypes.swift`, `Sources/Inference/MLXService.swift`, streaming adapters, tests
- Current state: `StreamAccumulator` tracks generated token IDs and already owns stop/tool cancellation, but there is no internal loop-detected finish signal.
- Change:
  1. Introduce an internal completion reason or event for loop detection.
  2. Add a conservative repetition heuristic in `StreamAccumulator`.
  3. Avoid introducing a non-standard OpenAI `finish_reason` unless explicitly intended; prefer preserving `stop` and exposing loop detection only through an internal or documented extension field if necessary.
- Why: this is implementable in this repo, but it is not a one-file tweak.

### 3.4 Expose existing KV quantization policy through configuration

- Files: `Sources/LLMServerModels/ServerConfig.swift`, `Sources/Inference/RuntimeConfig.swift`, config wiring/tests
- Current state: runtime already sets `kvBits`, `quantizedKVStart`, and `maxKV` through MLXLMCommon parameters, but the policy is hardcoded.
- Change:
  1. Add a user-facing config option for KV cache format or policy.
  2. Keep the implementation at the MLXLMCommon parameter level; do not add custom quantization logic to `KVCacheStore`.
  3. Verify supported values against actual MLXLMCommon capability before exposing `int4`.
- Why: this is a real gap, but only as configuration surface, not low-level cache implementation.

## Phase 4: Structural Cleanup Still Worth Doing

### 4.1 Fix `MenuBarViewModel` action injection pattern

- Files: `Sources/LLMServerUI/MenuBarViewModel.swift`, `Sources/LLMServerPlusUI/MenuBarController.swift`, related tests
- Current state: the initializer accepts action closures, but `MenuBarController` still calls `configureActions(...)` after init.
- Change:
  1. Remove the second-phase action wiring.
  2. Pass stop/quit actions at initialization time everywhere.
- Why: reduces mutability and startup complexity.

### 4.2 Decide whether `LLMServerPlusUI` still needs a `Providers` package dependency

- Files: `Package.swift`, `Sources/LLMServerPlusUI/*`
- Current state:
  - `LLMServerUI` no longer depends on `Providers`.
  - `LLMServerPlusUI` still declares a `Providers` dependency.
- Change: verify whether the app target truly needs that dependency and remove it if not.
- Why: maintain intended layering and reduce accidental coupling.

### 4.3 Clean up `ModelRuntime` / `MLXGenerationBackend` ownership boundaries

- Files: `Sources/Inference/ModelRuntime.swift`, `Sources/Inference/MLXGenerationBackend.swift`, `Sources/Inference/GenerationHelpers.swift`
- Current state: there is still overlapping responsibility around model caching, eviction, and helper logic.
- Change:
  1. Clarify ownership of model lifecycle vs request scheduling.
  2. Consolidate remaining duplicated lifecycle/helper behavior where practical.
- Why: this boundary matters before any future scheduler or cache work.

## Phase 5: Test And Documentation Follow-Through

Only add tests for items actually implemented from earlier phases.

### 5.1 Queue telemetry coverage

- Add tests for local `queueDepth()` forwarding in `MLXService`.
- Add tests for backpressure headers across OpenAI, Anthropic, and Gemini handlers.
- Add tests for the queue status endpoint if added.

### 5.2 SSE failure handling coverage

- Add tests proving SSE encoding failures are surfaced and terminate streams cleanly.

### 5.3 Prefix-cache retention/config coverage

- Add tests for configurable per-model prefix-cache retention.

### 5.4 Loop-detection coverage

- Add tests only if loop detection lands.
- Cover positive detection and false-positive resistance.

### 5.5 Documentation updates

- Update `API.md` for any queue telemetry/header/endpoint changes.
- Update `API.md` if provider health or `/models/health` semantics are clarified or changed.
- Update config documentation for any new prefix-cache or KV-cache options.

## Deferred / Research Only

These items should not be treated as normal implementation tasks in this repo until justified by profiling, upstream capability, or explicit product need.

- Continuous batching.
- Custom KV cache quantization implementation.
- Custom sliding-window KV cache implementation.
- Async CPU/GPU pipeline engine.
- Skip-logits prefill rewrite unless MLXLMCommon behavior is first verified.
- Worst-case graph reservation as a default feature.
- Model warm-pool/predictive loading.
- Permuted V-cache or cache padding optimizations.
- NUMA-aware scheduling.
- Request coalescing for identical prompts.
- Grammar-constrained local sampling for `response_format` unless product requirements make JSON-mode correctness a priority.

## Recommended Order

1. Fix local queue telemetry wiring.
2. Extend queue/backpressure reporting consistently.
3. Make SSE encoding failures visible.
4. Clarify `/models/health` and provider-health API semantics.
5. Extend prefix-cache retention and add observability.
6. Expose KV-cache format/policy configuration.
7. Revisit loop detection only if still desired after the above.
8. Perform smaller structural cleanup (`MenuBarViewModel` action injection, target dependency review, runtime/backend ownership cleanup).

## Execution Rules

1. Do not implement deferred/research items as routine refactors.
2. Each completed phase must leave `swift build` and `swift test` green.
3. If a change affects a public HTTP route, header, or config payload, update `API.md` in the same change.
4. Keep changes minimal and aligned with existing module boundaries.
5. Tests are part of each item's Definition of Done — write them alongside the implementation, not as a deferred Phase 5 batch. Phase 5 is a checklist, not a schedule.
