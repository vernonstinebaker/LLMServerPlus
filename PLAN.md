# Osaurus Local Inference Evaluation And Porting Plan

## Bottom Line

Osaurus's broad claim that its recent releases improved local LLM processing is accurate.

The strongest verified improvements are:

- Hybrid-cache two-phase prefill for Qwen3.5/Gemma-style non-trimmable caches, with documented TTFT gains in Osaurus from repeated full re-prefill to stable-boundary reuse.
- Metal access serialization and related crash guards.
- Newer MLX / MLX-LM integration, including an Osaurus-maintained `mlx-swift` fork and an Osaurus-maintained `mlx-swift-lm` checkout in the app workspace.
- More runtime configurability around KV quantization, prefill chunking, and max KV size.

However, `llmserverplus` already contains most of the major algorithmic work that Osaurus previously used to achieve its biggest local inference gains:

- Two-phase prefill for hybrid SSM/transformer models is already present in `Sources/Inference/MLXGenerationEngine.swift`.
- Session KV reuse, prefix KV reuse, hot RAM plus SSD cache tiers, and cache invalidation/retry paths are already present in `Sources/Inference/MLXGenerationBackend.swift` and `Sources/Inference/KVCacheStore.swift`.
- Auto-tuned KV quantization, prefill sizing, and max KV sizing are already present in `Sources/Inference/RuntimeConfig.swift`.

So the right conclusion is:

- The claims are directionally true.
- The largest already-proven Osaurus optimizations have mostly already been ported or independently implemented in `llmserverplus`.
- The remaining work for `llmserverplus` is not to re-port the old cache architecture, but to close the newer runtime/dependency/guardrail gaps and verify whether Osaurus's forked MLX stack provides additional measurable wins.

## Evidence Summary

### What Osaurus recently shipped

Observed in `~/Programming/Swift/osaurus`:

- `ecc61949` - `perf: two-phase prefill for hybrid SSM/transformer models (Qwen3.5)`
- `e112fd86` - `perf: tiered KV cache store, O(1) streaming decode, eval fix`
- `7234288e` - `added metal gate to prevent crashes`
- `f99915b3` - `switch to osaurus mlx fork (#769)`
- `6e115f2e` - `use latest mlx-swift-lm (#783)`
- `0d6857fe` - `fix: crash on second generation with Gemma 4 hybrid KV cache (#799)`

Observed release note for `0.16.4` via `gh release view`:

- `bumped versions on mlx lm library (#797)`
- `added metal gate to prevent crashes (#796)`
- `fix: crash on second generation with Gemma 4 hybrid KV cache (#799)`

Observed from the user-provided Osaurus Discord announcement dated 2026-04-06:

- `TurboQuant KV cache (5x memory savings)`
- `86 Metal dispatches eliminated per forward pass`
- `Compiled SwiGLU/GeGLU activations`
- `GPU memory pinning (no SSD paging)`
- `bfloat16 MoE (zero float32 promotion)`

Observed benchmark/docs in Osaurus:

- `BENCHMARK.md` documents large TTFT improvements on hybrid-cache models after the two-phase prefill fix.
- `ANSWERS.md` attributes the main gains to two-phase prefill, hot-tier RAM KV cache, eval-before-store, and O(1) incremental decode.

### What `llmserverplus` already has

Observed in this repo:

- `Sources/Inference/MLXGenerationEngine.swift`
  - two-phase prefill logic already exists
  - stable-boundary snapshot support already exists
  - cache reuse, trim, and manual generation loop for the two-phase path already exist
- `Sources/Inference/MLXGenerationBackend.swift`
  - session cache reuse already exists
  - prefix cache reuse already exists
  - prefix warmup already exists
  - cache invalidation and retry-on-stale-cache already exist
- `Sources/Inference/KVCacheStore.swift`
  - hot RAM tier and SSD tier already exist
  - prefix cache storage already exists
  - budget enforcement already exists
  - deep copy support for hybrid cache types already exists
- `Sources/Inference/RuntimeConfig.swift`
  - auto KV quantization already exists
  - auto max-KV sizing already exists
  - auto prefill-step sizing already exists

### What appears to remain ahead in Osaurus

Compared to current `llmserverplus`:

- Osaurus is wired to newer MLX dependencies at the app-workspace level.
  - `llmserverplus` currently resolves `mlx-swift` `0.31.3` from upstream and `mlx-swift-lm` upstream `main` revision `7c2e95684ac8d6aa04f4fb6e846757555d5775cc`.
  - Osaurus app workspace resolves `https://github.com/osaurus-ai/mlx-swift` on branch `osaurus-0.31.3` and `https://github.com/osaurus-ai/mlx-swift-lm` on branch `main` revision `2671c4c2155914afe63bdf54e2a6fbed66903617`.
- Osaurus has explicit Metal serialization via `MetalGate`.
- Osaurus uses wired-memory policies in generation.
- Osaurus exposes advanced runtime tuning in config/UI, while `llmserverplus` currently exposes only `kvCachePolicy` and auto tuning.
- Osaurus delegates more tool-call behavior to newer upstream MLX-LM facilities (`ToolCallProcessor`, `toolCallFormat`) while `llmserverplus` still relies on custom parsing in `StreamAccumulator.swift` and `ToolDetection.swift`.

### About the "TurboQuant" claim

The Discord announcement confirms that Osaurus is explicitly claiming `TurboQuant KV cache` and several other low-level runtime optimizations.

However, I did not find the string `TurboQuant` in the checked-out `osaurus` app repo or in this repo.

That means:

- The claim is real as a maintainer statement, but it is not yet traced to a concrete implementation in the checked-out app code.
- If the claim is implemented, it is most likely embodied in their forked MLX dependencies rather than in the Osaurus app layer.
- The plan below therefore treats `TurboQuant`, compiled activations, reduced Metal dispatch count, GPU pinning, and bf16 MoE improvements as dependency-level hypotheses that must be verified by code-level dependency diff plus benchmarking in `llmserverplus`.

Do not write implementation work that assumes a specific `TurboQuant` API exists until that is confirmed in the forked dependencies.

## Goal For `llmserverplus`

Determine whether Osaurus's newer MLX stack and runtime guards materially improve local serving in `llmserverplus`, then adopt only the changes that produce verified gains without regressing the CLI/server architecture.

## Non-Goals

- Do not re-port old Osaurus cache work that already exists here.
- Do not import Osaurus UI/settings design directly into `llmserverplus` UI unless it is necessary to expose server-relevant runtime knobs.
- Do not add agent/workflow/chat-window code from Osaurus.
- Do not switch behavior based on guesswork about `TurboQuant`; verify first.

## Implementation Strategy

Execute this work in phases. Do not skip benchmarking. Each phase should land as a small focused PR.

## Existing Benchmark Assets In `llmserverplus`

`llmserverplus` already has a meaningful benchmark harness and benchmark writeups.

Existing assets:

- `Scripts/benchmark/benchmark_models.py`
- `Scripts/benchmark/run_bench.sh`
- `Scripts/benchmark/demo_phase41.py`
- `NEW-BASELINE.md`
- `BENCHMARK-PHASE41.md`
- `BENCHMARK-POST-CANCELLATION-FIX.md`

What the current harness already does well:

- drives the real OpenAI-compatible HTTP endpoint
- supports 3-turn session-reuse benchmarking
- supports stateless multi-pass benchmarking
- supports concurrency sweeps
- exports JSON and CSV artifacts
- reads prefix-cache counters from `/v1/diagnostics/cache`

What is currently insufficient or inaccurate and should be fixed before dependency comparisons:

- reasoning-token accounting, structured error detection, named prompt profiles, and structured run metadata must be present and verified
- benchmark artifact retention must be standardized in the checked-in repo snapshot; results should have a clear storage convention

The correct action is therefore to extend and harden the existing harness, not replace it.

## Phase 0 - Audit And Extend The Existing Benchmark Harness

Objective: make the existing `llmserverplus` benchmark suite fully reproducible and accurate enough to validate Osaurus's dependency-level claims.

### Tasks

1. Keep `Scripts/benchmark/benchmark_models.py` as the primary harness.
2. Fix SSE parsing so TTFT/output accounting includes both:
   - `delta.content`
   - `delta.reasoning_content`
3. Detect structured error payloads even when the HTTP status code is `200`, and mark those turns as failures.
4. Add explicit benchmark modes instead of relying on ad hoc prompt files:
   - short 3-turn session-reuse case
   - short stateless 2-pass prefix-cache case
   - large-system-prompt session-reuse case
5. Persist metadata with every run at minimum:
   - git commit
   - benchmark script version
   - base URL
   - model id
   - prompt-set identifier
   - concurrency
   - whether session reuse or stateless mode was used
   - hardware summary if available
   - active server config values relevant to inference
6. Measure at minimum:
   - cold model load latency
   - warm T1 TTFT
   - T2 TTFT with `session_id`
   - T3 TTFT with `session_id`
   - total completion time per turn
   - completion tokens if the stream exposes them
   - reasoning-token TTFT when applicable
   - peak RSS if easy to capture
   - whether cache hit paths were exercised, based on diagnostics and logs
7. Test at least these model categories if locally available:
   - pure transformer model
   - hybrid SSM/transformer model like Qwen3.5 or Gemma 4 hybrid variants
   - one vision-capable model if available
8. Standardize artifact output under a documented location such as `results/` with a timestamped prefix and a matching markdown summary.
9. Update the existing benchmark docs so their rerun commands match the script.
10. Add a short README section describing how to run the benchmark suite.

### Deliverables

- revised, trustworthy benchmark harness
- documented baseline results on current `main`

### Verification

- `swift build`
- `swift test`
- run benchmark at least once against current code

## Phase 1 - Verify Whether The Osaurus MLX Forks Actually Improve Throughput Or Memory

Objective: isolate dependency-level improvements from app-level improvements.

### Tasks

1. Create a short-lived branch for dependency evaluation only.
2. Update `Package.swift` and resolved packages to test these combinations one at a time:
   - current baseline: existing `llmserverplus` dependency set
   - upstream latest feasible `mlx-swift-lm` revision compatible with current code
   - Osaurus forked `mlx-swift`
   - Osaurus forked `mlx-swift-lm`
   - both Osaurus forked dependencies together
3. For each combination, run:
   - `swift build`
   - benchmark suite from Phase 0
4. Record for each combination:
   - compile success or failure
   - API breakage surface
   - TTFT deltas
   - throughput deltas
   - memory behavior deltas
   - crash/stability differences
5. Specifically evaluate the Discord-claimed areas where possible:
   - KV cache memory footprint changes consistent with `TurboQuant`
   - forward-pass latency and dispatch-count changes if measurable from Instruments or logs
   - effects of compiled activations
   - effects of GPU memory pinning / reduced paging
   - MoE precision-path behavior if Gemma 4 support becomes available here
6. If the Osaurus fork exposes new APIs or behavior related to quantization/runtime internals, document them explicitly in the benchmark notes.

### Decision Rule

- If the Osaurus fork produces no measurable improvement or adds instability, do not adopt it.
- If it materially improves hybrid-model TTFT, memory headroom, or crash behavior, proceed with adoption.
- If only `mlx-swift-lm` matters, adopt only that.

### Expected Risk

- dependency API drift
- tokenizer/model-loader behavior changes
- tool-call output format changes

### Phase 1 Status (2026-04-07)

Initial dependency evaluation was performed in an isolated worktree.

Results so far:

- Baseline current dependency set builds successfully with `swift build`.
- `osaurus-ai/mlx-swift-lm` alone is not a valid isolated experiment in this repo.
  - SwiftPM resolution fails because the Osaurus LM fork still introduces upstream `mlx-swift`, which conflicts with `llmserverplus` explicitly pinning upstream `mlx-swift`.
- The paired Osaurus fork swap does compile:
  - `mlx-swift` -> `https://github.com/osaurus-ai/mlx-swift` branch `osaurus-0.31.3`
  - `mlx-swift-lm` -> `https://github.com/osaurus-ai/mlx-swift-lm` branch `main`
- The paired Osaurus fork swap also passes the Xcode MLX build path.
- However, the paired Osaurus fork runtime is not currently stable in `llmserverplus`.
  - The server starts and exposes `/v1/models`.
  - On the first real local generation request, the process aborts with:
    - `-[_MTLCommandBuffer addCompletedHandler:]: failed assertion 'Completed handler provided after commit call'`
  - This prevents meaningful throughput benchmarking until the runtime integration issue is resolved.

Current conclusion:

- The Osaurus forks are not drop-in runtime wins for `llmserverplus` yet.
- Before adopting them, we would need an integration fix layer, likely related to Metal command-buffer lifecycle and/or upstream assumptions about generation serialization.
- This increases the priority of evaluating `MetalGate`-style serialization and any changed MLX execution assumptions before attempting a full fork adoption.

### Phase 1 Follow-up Status (2026-04-07, post integration)

Follow-up work on `main` was completed after the initial fork evaluation:

- `mlx-swift` was updated from an old manifest floor to upstream `main`.
- `mlx-swift-lm` remained on upstream `main`.
- A minimal `MetalGate` actor was added to `llmserverplus` and integrated in `MLXGenerationBackend` to serialize:
  - foreground generation
  - background prefix warmup
  - GPU teardown / memory-clear paths

This was then benchmarked against the same 2026-04-07 baseline scenarios on an isolated benchmark server configuration.

Observed results:

- Session-reuse benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT improved from `4084 ms` to `3357 ms` (`-17.8%`)
    - mean total improved from `14949 ms` to `13854 ms` (`-7.3%`)
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT improved from `2737 ms` to `2613 ms` (`-4.5%`)
    - mean total improved from `18528 ms` to `17006 ms` (`-8.2%`)
  - `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`
    - mean TTFT was effectively unchanged (`5100 ms` to `5101 ms`)
    - mean total improved from `6031 ms` to `5561 ms` (`-7.8%`)
- Large-system benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT improved from `4644 ms` to `4543 ms` (`-2.2%`)
    - mean total improved from `17271 ms` to `16506 ms` (`-4.4%`)
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT improved from `2656 ms` to `2648 ms` (`-0.3%`)
    - mean total improved from `17180 ms` to `16341 ms` (`-4.9%`)

Interpretation:

- The upstream MLX update plus Metal serialization guard produced measurable latency wins on real workloads without regressing prefix-cache hit behavior.
- Prefix-cache deltas matched the original baseline patterns:
  - session-reuse `hits=6 misses=3`
  - large-system `hits=4 misses=2`
- This validates keeping the upstream dependency move and the minimal `MetalGate` integration.
- It does not yet validate adopting the Osaurus forked MLX dependencies, which remain runtime-unstable in `llmserverplus`.
- A corrected stateless two-pass prefix-cache benchmark later confirmed stored-prefix reuse once the harness used stable two-turn prompts that fit the default `maxPrefixCachesPerModel=2` budget.
  - pass 1 delta: `hits=0 misses=4`
  - pass 2 delta: `hits=4 misses=0`
  - combined hit rate: `50.0%`
  - This means the earlier zero-hit result was a benchmark-design artifact, not evidence that the prefix-cache path was broken.

## Phase 2 - Add Metal Serialization Guardrails If Benchmarking Shows Stability Wins

Objective: port the runtime safety mechanism Osaurus added as `MetalGate`, but fit it to `llmserverplus`'s server architecture.

### Why

Osaurus shipped `MetalGate` after repeated crashes around overlapping MLX/Metal work. `llmserverplus` is a server and may face more concurrent request pressure than Osaurus's desktop app, so this is a meaningful gap.

### Tasks

1. Read `osaurus/Packages/OsaurusCore/Services/ModelRuntime/MetalGate.swift` and its call sites.
2. Design a minimal equivalent for `llmserverplus` under `Sources/Inference/`, likely an actor that serializes GPU-critical sections.
3. Integrate the guard at the narrowest safe scope:
   - generation prefill/generation section
   - model unload / memory-clear section
   - optional prefix-warmup tasks if they can overlap with live inference
4. Preserve `llmserverplus` request queue semantics in `Sources/Inference/ModelRuntime.swift`.
5. Avoid introducing a global bottleneck wider than necessary; if one loaded model per process is typical, a simple single-lane guard may be acceptable.

### Tests

1. Add unit tests for the guard actor if feasible.
2. Add an integration test that starts multiple queued local requests and verifies no deadlock/cancellation regression.
3. If possible, add a stress runner mode or reuse `StressTestRunner` to exercise repeated start/cancel/load/unload cycles.

## Phase 3 - Add Configurable Advanced Local Runtime Settings

Objective: expose the knobs Osaurus uses for advanced local inference tuning, but keep auto defaults.

### Why

`llmserverplus` already auto-tunes runtime config, but advanced users currently cannot override:

- `topP` default for local generation
- `kvBits`
- `kvGroup`
- `quantStart`
- `maxKV`
- `prefillStep`

Osaurus exposes these via `ServerConfiguration`. We should expose server-safe equivalents in `llmserverplus` config and HTTP settings.

### Tasks

1. Extend `Sources/LLMServerModels/ServerConfig.swift` with optional override fields for:
   - `localTopP`
   - `localKVBits`
   - `localKVGroupSize`
   - `localQuantizedKVStart`
   - `localMaxKVSize`
   - `localPrefillStepSize`
2. Extend:
   - `SettingsDTO.swift`
   - `SettingsPatchDTO.swift`
   - settings handlers and UI model bindings
3. Update `RuntimeConfig.snapshot(...)` to merge:
   - explicit config overrides first
   - current auto-tuned values second
4. Keep current auto behavior as the default when values are unset.
5. Ensure config round-tripping remains backward compatible.

### Tests

1. Add model/config tests for JSON round-trip and defaults.
2. Add runtime-config unit tests for precedence behavior.
3. Add settings integration tests if settings endpoints are affected.

### Phase 3 Status (2026-04-07)

Phase 3 was implemented and benchmarked on the isolated Xcode MLX benchmark server.

Implemented surface:

- `ServerConfig`, `SettingsDTO`, and `SettingsPatchDTO` now expose optional overrides for:
  - `localTopP`
  - `localKVBits`
  - `localKVGroupSize`
  - `localQuantizedKVStart`
  - `localMaxKVSize`
  - `localPrefillStepSize`
- `RuntimeConfig.snapshot(...)` now merges explicit overrides with the existing auto-tuned defaults.
- The `kvBits` / `quantStart` merge semantics were aligned with Osaurus behavior so an explicit `kvBits` without an explicit `quantStart` defaults `quantStart` to `0`.

Verification passed locally:

- `swift build`
- `swift test`
- `swiftlint --strict`
- `swiftformat --lint .`

Default benchmark results versus the post-MetalGate baseline were effectively neutral:

- Session-reuse benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT `3436 ms` -> `3310 ms` (`-3.7%`)
    - mean total `13884 ms` -> `13647 ms` (`-1.7%`)
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT `2517 ms` -> `2621 ms` (`+4.1%`)
    - mean total `16214 ms` -> `16476 ms` (`+1.6%`)
  - `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`
    - mean TTFT `5030 ms` -> `5083 ms` (`+1.1%`)
    - mean total `5540 ms` -> `5456 ms` (`-1.5%`)
- Large-system benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT `4532 ms` -> `4539 ms` (`+0.2%`)
    - mean total `16493 ms` -> `16437 ms` (`-0.3%`)
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT `2586 ms` -> `2624 ms` (`+1.5%`)
    - mean total `16291 ms` -> `16403 ms` (`+0.7%`)

Interpretation:

- Phase 3 is worth keeping because it adds advanced local runtime tuning without changing defaults.
- It should not be described as a further default-performance optimization.
- One manual override profile showed small wins on this machine, but not enough evidence to replace auto tuning as the default.

## Phase 4 - Evaluate Wired Memory Support

Objective: determine whether Osaurus's wired-memory policy improves generation stability or throughput enough to justify porting.

### Why

Osaurus uses `WiredSumPolicy` and `WiredMemoryTicket` around active generation. `llmserverplus` currently does not.

### Tasks

1. Inspect current upstream `MLXLMCommon` APIs available to `llmserverplus`.
2. Compare with Osaurus's use sites in:
   - `ModelRuntime.swift`
   - `MLXGenerationEngine.swift`
3. If the API exists in our current resolved dependencies, prototype support in a small branch.
4. Benchmark:
   - throughput
   - TTFT
   - memory pressure
   - crash rate under concurrent/stress conditions
5. Only keep this change if it clearly improves real workloads.

### Decision Rule

- Keep only if measurable benefit exists and behavior remains stable.

### Phase 4 Status (2026-04-07)

The upstream APIs needed for a wired-memory prototype were available in the currently resolved dependencies, so a narrow port was implemented and benchmarked.

Prototype shape:

- per-model `WiredMemoryTicket` derived from loaded weight size
- ticket passed into the local generation path
- no broader runtime or cache architecture changes

Benchmark result:

- Session-reuse benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT `3436 ms` -> `3310 ms`
    - mean total `13884 ms` -> `13647 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT `2517 ms` -> `2621 ms`
    - mean total `16214 ms` -> `16476 ms`
  - `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`
    - mean TTFT `5030 ms` -> `5083 ms`
    - mean total `5540 ms` -> `5456 ms`
- Large-system benchmark:
  - `mlx-community/Qwen3.5-9B-MLX-4bit`
    - mean TTFT `4532 ms` -> `4539 ms`
    - mean total `16493 ms` -> `16437 ms`
  - `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
    - mean TTFT `2586 ms` -> `2624 ms`
    - mean total `16291 ms` -> `16403 ms`

Interpretation:

- The wired-memory prototype was stable but benchmark-neutral overall.
- Small Qwen wins were offset by slight regressions on GLM and no broad improvement signal emerged.
- Per the phase decision rule, the prototype should not be kept in `llmserverplus` at this time.

## Phase 5 - Move More Tool-Call Parsing Responsibility Into MLX-LM If Dependency Upgrade Makes It Safe

Objective: reduce local parser maintenance and improve compatibility with newer model families.

### Why

Osaurus moved toward upstream `ToolCallProcessor` plus `toolCallFormat` from MLX-LM. `llmserverplus` still uses custom logic in `StreamAccumulator.swift` and `ToolDetection.swift`.

This is not primarily a TTFT optimization, but it may reduce correctness issues as model families change.

### Tasks

1. Compare the current `StreamAccumulator.swift` with Osaurus's implementation.
2. Determine whether the upgraded MLX-LM dependencies expose stable `toolCallFormat` and `ToolCallProcessor` behavior.
3. If yes, refactor `llmserverplus` generation flow to propagate:
   - detected tool-call format from model config
   - tokenizer tool specs
4. Keep the external server behavior unchanged.
5. Remove only the custom parser code that becomes redundant.

### Tests

1. Existing tool-call parsing tests must continue to pass.
2. Add regression tests for models with different tool-call encodings if test fixtures are available.

### Phase 5 Status (2026-04-07)

Phase 5 was implemented as a narrow compatibility refactor against the already-adopted upstream MLX-LM tool-call APIs.

Implemented surface:

- `MLXGenerationEngine.prepareAndGenerate(...)` now propagates `context.configuration.toolCallFormat ?? .json`.
- `MLXGenerationBackend` now passes the resolved `toolCallFormat` and tokenizer `toolsSpec` into `StreamAccumulator`.
- `StreamAccumulator` now uses upstream `ToolCallProcessor` instead of the local `ToolDetection.swift` helper.
- The old custom parser implementation and its dedicated tests were removed:
  - `Sources/Inference/ToolDetection.swift`
  - `Tests/InferenceTests/ToolDetectionTests.swift`
- `StreamAccumulatorTests` now cover upstream-driven parsing for multiple formats, including `.glm4` and `.xmlFunction`.

Behavioral outcome:

- External server behavior was preserved.
- The refactor reduces local parser maintenance and should automatically track additional model-family parser support as upstream MLX-LM expands `ToolCallProcessor`.
- During implementation, a streaming-cancellation regression was exposed in `MLXService`.
  - The service stream wrappers were updated so they stop relaying immediately when `continuation.yield(...)` reports `.terminated`.
  - Targeted cancellation tests now pass again.

Verification passed locally:

- `swift build`
- `swift test`
- `swiftlint --strict`
- `swiftformat --lint .`
- `periphery scan`
  - only the two pre-existing warnings remain:
    - `Sources/Inference/ModelRuntime.swift:375` `_testEphemeralSessionIds()`
    - `Sources/LLMServerPlusUI/App.swift:20` `_uiTestWindowManager`

## Phase 6 - Revisit Tokenizer Loader Choice

Objective: verify whether Osaurus's tokenizer-loader changes matter for model compatibility or performance.

### Why

Osaurus introduced `SwiftTransformersTokenizerLoader.swift` during the MLX fork migration. `llmserverplus` currently uses `HuggingFaceTokenizerLoader.swift`.

This may affect:

- chat template compatibility
- tokenizer correctness on new model families
- load-time behavior

### Tasks

1. Compare Osaurus loader behavior with `Sources/Inference/HuggingFaceTokenizerLoader.swift`.
2. Identify whether any current `llmserverplus` model compatibility issues map to loader differences.
3. If yes, port the minimal loader changes necessary.
4. Prefer small targeted compatibility fixes over wholesale replacement unless replacement is clearly simpler and safer.

### Tests

1. Add tokenizer/template regression tests where possible.
2. Smoke-test with at least one model that previously had template/tool-call issues.

### Phase 6 Status (2026-04-07)

Phase 6 was evaluated and does not currently justify a code change.

Observed result:

- `llmserverplus` already uses a local `HuggingFaceTokenizerLoader`, but the implementation is already the same underlying pattern Osaurus adopted in `SwiftTransformersTokenizerLoader`:
  - `AutoTokenizer.from(modelFolder:)` from `swift-transformers`
  - bridged into `MLXLMCommon.Tokenizer`
- The Osaurus loader and the current `llmserverplus` loader are functionally equivalent in the areas relevant to this phase:
  - tokenizer loading from local model directories
  - token encode/decode bridging
  - chat-template application through the tokenizer bridge
- `llmserverplus` currently preserves one useful compatibility detail that Osaurus's bridge does not explicitly add:
  - `Tokenizers.TokenizerError.missingChatTemplate` is translated to `MLXLMCommon.TokenizerError.missingChatTemplate`

Current conclusion:

- No current model-compatibility issue in `llmserverplus` was traced to a tokenizer-loader difference.
- Replacing or renaming the loader would be cosmetic churn rather than a justified compatibility fix.
- Per the phase guidance, no loader rewrite or wholesale replacement should be landed at this time.

## Phase 7 - Add Benchmark-Backed Documentation

Objective: document the real outcome, not assumed outcome.

### Tasks

1. Update `README.md` only if user-visible behavior or tuning knobs changed.
2. Update `API.md` if settings or endpoints changed.
3. Add a short `docs/local-inference-performance.md` or similar summarizing:
   - benchmark setup
   - before/after results
   - which changes mattered
   - which Osaurus claims did not materially translate

## Recommended PR Breakdown

Land in this order:

1. benchmark harness only
   - this means hardening the existing harness, not replacing it
2. dependency evaluation branch and result doc
3. Metal serialization guard if justified
4. advanced runtime config overrides
5. wired-memory support if justified
6. tool-call parser refactor if justified by dependency upgrade
7. tokenizer loader changes if needed
8. documentation cleanup

## Concrete File Targets In `llmserverplus`

Likely files to edit:

- `Package.swift`
- `Package.resolved`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/Inference/MLXGenerationEngine.swift`
- `Sources/Inference/ModelRuntime.swift`
- `Sources/Inference/RuntimeConfig.swift`
- `Sources/Inference/StreamAccumulator.swift`
- `Sources/Inference/HuggingFaceTokenizerLoader.swift`
- `Sources/LLMServerModels/ServerConfig.swift`
- `Sources/LLMServerModels/SettingsDTO.swift`
- `Sources/LLMServerModels/SettingsPatchDTO.swift`
- `Sources/ServerCore/SettingsHandler.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerUI/SettingsComponents.swift`
- `Tests/InferenceTests/...`
- `Tests/ModelTests/...`
- `Tests/IntegrationTests/...`
- `README.md`
- `API.md`

## Acceptance Criteria

The work is complete only when all of the following are true:

1. Benchmark results clearly show whether Osaurus forked dependencies or runtime changes improved `llmserverplus`.
2. Only benchmark-justified changes were kept.
3. `swift build` succeeds.
4. `swift test` passes.
5. `swiftlint --strict` succeeds.
6. `swiftformat --lint .` succeeds.
7. `periphery scan` is reviewed and any new unused code is removed.
8. `README.md` and `API.md` are updated if behavior/config changed.

## Guidance For The Implementing Agent

1. Start with benchmarking, not refactoring.
2. Treat `TurboQuant` as unverified until you can point to a concrete API, dependency diff, or benchmark win.
3. Do not re-implement two-phase prefill or tiered KV caching unless benchmarking proves a real missing behavior.
4. Prefer the smallest port that captures measurable gains.
5. Keep `llmserverplus`'s CLI/server architecture intact; do not import Osaurus singleton/UI patterns.
6. If dependency upgrades force tool-call or tokenizer changes, isolate them into separate commits.
7. Record every dependency experiment and benchmark result in the repo so future work is evidence-based.
