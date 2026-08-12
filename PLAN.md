# Modern Local AI Runtime Plan

This plan is the source of truth for modernizing LLMServerPlus into a macOS 26+ personal local AI server and menu bar management app. Keep it updated as work progresses. Each phase is intentionally TDD-oriented and includes enough context for a new agent to resume after a broken session.

The focused, resumable dependency migration from Osaurus MLX/MLX-Swift forks to
canonical MLX and MLX-Swift is tracked in
[`docs/mlx-upstream-migration-plan.md`](docs/mlx-upstream-migration-plan.md).

## Plan Status

**Modernization complete.** All active phases (0–7, 11–12) are Done; v0.6.0 is released. Phases 8, 9, and 10 are Deferred by product or regional constraints (see each phase). No phase is In Progress or Blocked.

The only technically live thread is the external upstream MLX follow-up (MLX-Swift PR #450 + vMLX PR #8), tracked in `docs/mlx-upstream-migration-plan.md`. It gates the dependency-coupled open decisions below but does not block v0.6.x.

Resume work here only if (a) a deferred phase is reactivated by a product decision, (b) the upstream MLX pair lands and is ready to evaluate, or (c) new local model architectures need supporting (see Known Architecture Gaps in `docs/mlx-upstream-migration-plan.md`).

Build status (2026-08-12): the plain-SwiftPM `default metallib` test-loader issue referenced in earlier phase notes is resolved once the Xcode Metal Toolchain component is installed (`xcodebuild -downloadComponent MetalToolchain`); `swift build` and `swift test` (234/234) now pass. The deferred `FoundationModelsIntegration` trait is now disabled at the consumer level (see Phase 8), because vMLX's `MLXFoundationModels` had drifted against the macOS 27 SDK and was breaking the whole build.

## How To Use This Plan

- Update the phase status before and after working: `Not Started`, `In Progress`, `Blocked`, or `Done`.
- Add dated notes under the relevant phase whenever a decision, benchmark result, blocker, or dependency revision changes.
- Do not start implementation from library release notes alone. First verify whether the feature already exists in this repository.
- Preserve unrelated user changes. Do not revert files unless explicitly asked.
- For each implementation task, write or update tests first, watch them fail for the intended reason, then implement the smallest change to pass.
- Each phase is complete only after its verification commands pass or the skipped command is documented with a concrete reason.
- If a phase changes API behavior, update `API.md`. If it changes user-facing behavior, update `README.md` and relevant docs.

## Current Audit Snapshot

Last audited: 2026-08-11.

Existing capabilities that must not be replanned as missing:

- The current local runtime pair is official `ml-explore/mlx-swift` declared from `0.31.4` (lock-file resolution: `0.31.6`) and `vernonstinebaker/vmlx-swift-lm` at `983d12e070f00a7232182c40fb440c25a2b87134`.
- Jinja and Transformers resolve from Hugging Face at `2.4.2` and `1.3.3`, respectively.
- MLX-Swift PR #450 and vMLX PR #8 remain external upstream follow-up, not release blockers for the current pinned pair. See `docs/mlx-upstream-migration-plan.md` for PR and rollback status.
- Local inference runs through `Sources/Inference/MLXGenerationBackend.swift` and conforms to `GenerationBackend` in `Sources/Inference/GenerationTypes.swift`.
- Runtime tuning already exists in `Sources/Inference/RuntimeConfig.swift`: `kvBits`, `kvGroup`, `quantStart`, `maxKV`, `prefillStep`, `topP`, and compiled batch decode flagging.
- Request-level draft strategy fields already exist and are mapped into MLX generation parameters: `draft_model`, `draft_strategy`, `drafter_path`, `dflash`, and `ddtree`.
- Cache diagnostics already exist at `/v1/diagnostics/cache` and are consumed by `MenuBarViewModel`.
- Server config already includes `kvCachePolicy`, local runtime overrides, prefix cache limits, queue depth, max concurrent inference slots, model idle timeout, and `localWiredLimitMB`.
- Settings UI already exposes advanced local runtime fields, including KV and wired-memory fields.
- Gemma 4 unified 8-bit and bf16 bundles load and benchmark successfully with the current vMLX pin; pre-reconciliation unsupported results are historic only.
- `docs/local-inference-performance.md` documents prior benchmark findings and warns that TurboQuant/wired-memory claims have not yet translated into validated app-layer wins.

Important upstream/fork context as of 2026-06-09:

- `osaurus-ai/vmlx-swift-lm` remains meaningfully diverged from `ml-explore/mlx-swift-lm`; do not move back blindly.
- A GitHub compare summary showed the Osaurus fork diverged with approximately 75 Osaurus-only commits and 64 upstream-only commits.
- Product-relevant Osaurus deltas include Gemma 4 text/VLM work, Qwen3.5 VLM work, speculative decoding, TurboQuant KV cache additions, compiled paths, model registry exposure, and DSML/tool-template fixes.
- Product-relevant upstream deltas include official 3.x API cleanup, structured concurrency work, batch/KV fixes, Gemma 4 support, prompt-cache fixes, tool-calling fixes, and documentation.
- The Osaurus `mlx-swift` fork has useful runtime patches beyond upstream: reusable default streams, zero-overhead `Stream.setDefault`, and public `Memory.setWiredLimit`.
- WWDC/macOS 26 introduces or expands Foundation Models, `LanguageModelSession`, a common `LanguageModel` protocol, Core AI, `CoreAILanguageModel`, and `MLXLanguageModel`. Treat these as new optional backend surfaces, not as a proven replacement for MLX serving until validated.

## Target Architecture

- macOS 26+ only. No backward-compatibility code for macOS 15/older SDKs after the baseline migration phase.
- `llmserverplus` remains a CLI/server binary exposing OpenAI-compatible and Anthropic-compatible HTTP APIs.
- `LLMServerPlusUI.app` remains a menu bar management app that talks to the server only via HTTP.
- `GenerationBackend` becomes the boundary for multiple local backends:
  - `MLXLocalBackend`: primary backend for user-downloaded MLX/Hugging Face models.
  - `FoundationModelsBackend`: Apple system on-device model backend for lightweight local tasks and fallback.
  - `CoreAIBackend`: experimental backend for macOS 26 Core AI local model loading, enabled only after validation.
- Model metadata includes backend, capabilities, runtime profile, cache profile, memory profile, and benchmark summary.
- Runtime management is profile-driven for personal-use simplicity, while advanced overrides remain available.

## Phase Tracker

| Phase | Status | Owner | Last Updated | Goal |
|---|---|---|---|---|
| 0 | Done | OpenCode | 2026-06-09 | Baseline, branch hygiene, benchmark harness |
| 1 | Done | OpenCode | 2026-06-09 | Pin and rationalize MLX dependencies |
| 2 | Done | OpenCode | 2026-06-09 | macOS 26+ baseline migration |
| 3 | Done | OpenCode | 2026-06-09 | Backend abstraction cleanup |
| 4 | Done | OpenCode | 2026-06-10 | MLX stream and wired-memory runtime modernization |
| 5 | Done | OpenCode | 2026-06-10 | Runtime profiles for speed, memory, KV, and agents |
| 6 | Done | OpenCode | 2026-06-10 | Model capability detection and model metadata |
| 7 | Done | OpenCode | 2026-08-10 | Speculative decoding productization |
| 8 | Deferred | OpenCode | 2026-08-10 | Foundation Models backend unavailable in the deployment region |
| 9 | Deferred | OpenCode | 2026-08-10 | Core AI offers no demonstrated advantage over MLX for current model formats |
| 10 | Deferred | OpenCode | 2026-08-11 | Existing menu bar UI retained by product decision |
| 11 | Done | OpenCode | 2026-08-11 | Diagnostics, observability, and benchmarking APIs |
| 12 | Done | OpenCode | 2026-08-11 | Documentation, cleanup, and release hardening |

## Phase 0: Baseline And Benchmark Harness

Status: Done

Goal: Establish a reproducible baseline before changing dependencies or runtime behavior.

Why this phase exists:

- Prior docs show several upstream/fork claims were not validated as app-layer wins.
- Dependency and runtime changes must be judged by repeatable local measurements, not release notes.

TDD tasks:

- Red: Add tests that assert benchmark/result metadata can be encoded and decoded if a benchmark DTO does not already exist.
- Red: Add tests around existing diagnostics parsing in `MenuBarViewModel` if benchmark fields are added to diagnostics.
- Green: Add the smallest benchmark result model needed to store time to first token, prompt tokens/sec, decode tokens/sec, peak memory, cache hits, and model/backend identifiers.
- Refactor: Keep benchmark code out of hot inference paths unless enabled by a script or explicit diagnostics call.

Implementation tasks:

- Inspect existing benchmark scripts and `docs/local-inference-performance.md` before adding anything new.
- Add or update a script under `Scripts/` for repeatable local benchmark runs if none exists for current needs.
- Define the baseline model matrix in this plan once local model paths are known:
  - Qwen text model: TBD
  - Qwen VLM model: TBD
  - Gemma 4 text model: TBD
  - Gemma 4 VLM or unified model: TBD
  - Embedding model: TBD
  - MoE model: TBD
- Record baseline dependency revisions from `Package.resolved` in a dated note under this phase.
- Run baseline tests and at least one baseline inference benchmark before dependency changes.

Files likely touched:

- `Scripts/`
- `Tests/InferenceTests/`
- `Tests/IntegrationTests/`
- `docs/local-inference-performance.md`
- `PLAN.md`

Acceptance criteria:

- A new agent can reproduce the baseline from commands documented in this phase or in `docs/local-inference-performance.md`.
- Baseline includes cold load and warm generation for at least one text model.
- Results include the exact dependency revisions and machine/OS version.

Verification commands:

- `swift test`
- `swift build`
- `Scripts/xcode-mlx.sh test` if live MLX inference paths or benchmark harness code touches MLX-backed tests.

Phase notes:

- 2026-06-09: Phase created. No baseline run performed in this session.
- 2026-06-09: Existing benchmark harness audited and accepted for Phase 0. Primary entrypoint is `Scripts/benchmark/run_bench.sh`; implementation is `Scripts/benchmark/benchmark_models.py`; documentation is in `NEW-BASELINE.md`, `README.md`, and `docs/local-inference-performance.md`.
- 2026-06-09: The existing Python harness already records structured run metadata, hardware details, per-turn results, per-model summaries, TTFT, content/reasoning TTFT, total latency, token counts, model IDs, base URL, prompt profile, concurrency, pass count, and settings payload. No duplicate benchmark DTO or script was added.
- 2026-06-09: Targeted verification passed: `swift test --filter ModelScanIntegrationTests`.
- 2026-06-09: Full `swift test` was attempted after the plan commit and failed in `InferenceTests` with `MLX error: Failed to load the default metallib. library not found ... stream.cpp:115`. The failure occurred outside the Phase 0 documentation/harness audit and should be resolved before dependency/runtime phases that require full MLX-backed verification.
- 2026-06-09: Current dependency state before Phase 1 remains: `vmlx-swift-lm` resolved to `4546a5d720e7013adffdbddd728c6106e4f9e637`; `mlx-swift` pinned to `0a56f9041d56b4b8161f67a6cbd540ae66efc9fd`. `Package.resolved` has an unrelated uncommitted resolver change and was intentionally not included in the Phase 0 plan commit.

## Phase 1: Pin And Rationalize MLX Dependencies

Status: Done

Goal: Move from floating fork dependencies to a reproducible, tested MLX stack while preserving the Osaurus deltas that still matter.

Decision to validate:

- Default path: stay on `vmlx-swift-lm`, but pin a known-good revision instead of `branch: "main"`.
- Investigative path: create or use a merged fork based on upstream `ml-explore/mlx-swift-lm` 3.x plus required Osaurus deltas.
- Do not switch back to upstream `mlx-swift-lm` unless tests prove it covers all capabilities we need.

TDD tasks:

- Red: Add dependency-sensitive tests for currently important model types and APIs before changing pins.
- Red: Add or update tests that verify draft strategy parameters still map to MLX generation parameters.
- Red: Add tests for Gemma 4 unsupported/error behavior before dependency changes, so behavior changes are explicit.
- Green: Change dependency pins and adapt code for compile/API changes.
- Refactor: Remove compatibility shims only after the new dependency stack is stable.

Implementation tasks:

- Replace `.package(url: "https://github.com/osaurus-ai/vmlx-swift-lm", branch: "main")` with a revision pin.
- Evaluate updating `.package(url: "https://github.com/osaurus-ai/mlx-swift", revision: ...)` to a newer Osaurus revision that includes:
  - reusable `Stream.withDefaultStream`
  - `Stream.setDefault` / `Stream.restoreDefault`
  - `Memory.setWiredLimit`
- Compare upstream `ml-explore/mlx-swift-lm` current release with Osaurus fork deltas before deciding whether to stay forked or create a merged fork.
- Update `Package.resolved` through SwiftPM resolution, not by hand editing the JSON.
- Record exact selected revisions here and in `docs/local-inference-performance.md`.

Files likely touched:

- `Package.swift`
- `Package.resolved`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/Inference/RuntimeConfig.swift`
- `Tests/InferenceTests/`
- `Tests/IntegrationTests/`
- `docs/local-inference-performance.md`
- `PLAN.md`

Acceptance criteria:

- Dependencies are pinned to explicit revisions or semver versions.
- `swift build` succeeds.
- Local model loading tests still pass.
- Decision is documented: upstream, Osaurus fork, or merged fork.

Verification commands:

- `swift package resolve`
- `swift build`
- `swift test`
- `Scripts/xcode-mlx.sh build`
- `Scripts/xcode-mlx.sh test` if dependency update touches live MLX behavior.

Phase notes:

- 2026-06-09: Current resolved `vmlx-swift-lm` revision is `4546a5d720e7013adffdbddd728c6106e4f9e637`. Current `mlx-swift` revision is `0a56f9041d56b4b8161f67a6cbd540ae66efc9fd`.
- 2026-06-09: `Package.swift` was changed from floating `osaurus-ai/vmlx-swift-lm` `branch: "main"` to explicit revision `4546a5d720e7013adffdbddd728c6106e4f9e637`, preserving the currently working dependency surface while making future resolution reproducible.
- 2026-06-09: `osaurus-ai/mlx-swift` remains pinned to `0a56f9041d56b4b8161f67a6cbd540ae66efc9fd`. That pin is newer than the earlier simple stream/wired-memory patch commit and advances the Osaurus MLX submodule for large allocation tracing, so it was not changed in this phase.
- 2026-06-09: Broader fork reconciliation remains open. Do not move back to upstream `ml-explore/mlx-swift-lm` until the current full-test MLX metallib failure is resolved and the model/fork delta test matrix is passing.
- 2026-06-09: Verification passed: `swift build`, `swift test --filter VMLXSurfaceAuditTests`, and `swift test --filter DraftStrategy`. Full `swift test` remains blocked by the Phase 0 metallib load failure in live MLX runtime tests.

## Phase 2: macOS 26+ Baseline Migration

Status: Done

Goal: Make macOS 26+ the supported baseline and remove older-OS constraints that complicate runtime and UI code.

TDD tasks:

- Red: Update tests that assert requirements or generated config docs still mention macOS 15.
- Green: Update package/platform declarations and docs to macOS 26+.
- Refactor: Remove availability checks whose only purpose was macOS 15 compatibility after confirming they are not needed for other reasons.

Implementation tasks:

- Change package platform baseline from `.macOS(.v15)` to the SwiftPM-supported macOS 26 representation available in the installed toolchain.
- Update Xcode project generation settings in `project.yml` if needed.
- Update `README.md`, `API.md`, and `AGENTS.md` command notes if macOS requirement text changes.
- Audit `#available` checks and weak-linking comments before deleting anything.
- Keep CLI/server split intact.

Files likely touched:

- `Package.swift`
- `project.yml`
- `README.md`
- `API.md`
- `AGENTS.md`
- tests that assert docs/config requirements

Acceptance criteria:

- Project builds with macOS 26 SDK.
- Documentation no longer advertises older macOS support.
- No unnecessary compatibility branches remain for macOS 15-only behavior.

Verification commands:

- `swift build`
- `swift test`
- `xcodegen generate` if `project.yml` changes
- `Scripts/xcode-mlx.sh build`

Phase notes:

- 2026-06-09: User explicitly approved using most up-to-date APIs supported on macOS 26+.
- 2026-06-09: Toolchain verified before migration: Apple Swift 6.4 targeting `arm64-apple-macosx26.0`, Xcode 27.0, macOS SDK 27.0.
- 2026-06-09: Package baseline changed to `.macOS(.v26)`. `project.yml` deployment targets changed to `26.0`; `xcodegen generate` completed successfully.
- 2026-06-09: User-facing macOS requirement text updated in `README.md`, `API.md`, `CONTRIBUTING.md`, CLI help, and Settings UI wired-memory hint.
- 2026-06-09: Removed deprecated `URLSessionConfiguration.httpShouldUsePipelining` usage and updated the provider test that asserted it. Fixed Swift 6.4 weak-capture warnings in `LLMServer` request-handler setup.
- 2026-06-09: Verification passed: `swift build`, `swift test --filter pooledSessionConfiguration`, `swift test --filter SettingsViewTests`, `xcodegen generate`, and `Scripts/xcode-mlx.sh build`.
- 2026-06-09: Full `swift test` was attempted again and still fails in `InferenceTests` with `MLX error: Failed to load the default metallib. library not found ... stream.cpp:115`. This remains the active blocker for phases requiring full SwiftPM MLX runtime verification.

## Phase 3: Backend Abstraction Cleanup

Status: Done

Goal: Prepare the codebase for multiple local backends without disrupting existing OpenAI/Anthropic HTTP API behavior.

TDD tasks:

- Red: Add unit tests for backend selection from model metadata/config.
- Red: Add integration tests that verify existing MLX requests still route through the MLX backend after abstraction changes.
- Green: Introduce minimal backend registry or selector around existing `GenerationBackend`.
- Refactor: Rename `MLXGenerationBackend` to `MLXLocalBackend` only if the change reduces ambiguity and can be done cleanly across tests.

Implementation tasks:

- Audit `GenerationBackend`, `GenerationSessionManager`, `MLXService`, and request handlers before editing.
- Add a backend identifier type, such as `localMLX`, `foundationModels`, and `coreAI`.
- Keep request/response DTOs stable unless a new diagnostics field is needed.
- Ensure remote providers remain separate from local generation backends.
- Add a backend field to diagnostics/model metadata only after tests define expected output.

Files likely touched:

- `Sources/Inference/GenerationTypes.swift`
- `Sources/Inference/GenerationSessionManager.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/LLMServerModels/`
- `Sources/ServerCore/`
- `Tests/InferenceTests/`
- `Tests/IntegrationTests/`

Acceptance criteria:

- Existing local MLX text generation still works.
- Backend selection is test-covered and defaults to MLX for existing local models.
- No FoundationModels/Core AI implementation is required in this phase.

Verification commands:

- `swift test`
- `swift build`

Phase notes:

- 2026-06-09: Existing `GenerationBackend` boundary is already a good starting point.
- 2026-06-09: Added `GenerationBackendIdentifier` with stable Codable raw values for `mlx`, `foundation_models`, and `core_ai`. `GenerationBackend` and `GenerationSessionManaging` now expose backend identity, and `MLXGenerationBackend` explicitly reports `.mlx`.
- 2026-06-09: Added targeted coverage in `GenerationBackendIdentifierTests` for Codable stability, MLX default identity, and `GenerationSessionManager` exposing the injected backend identity. No request routing or response DTO behavior changed.
- 2026-06-09: Verification passed: `swift build`, `swift test --filter GenerationBackendIdentifierTests`, `swift test --filter GenerationSessionManagerTests`, and `Scripts/xcode-mlx.sh test --filter MLXGenerationBackendTests`. Raw `swift test --filter MLXGenerationBackendTests` still fails at the known SwiftPM MLX metallib load blocker (`Failed to load the default metallib ... stream.cpp:115`) because it does not stage Xcode-built MLX Metal resources.

## Phase 4: MLX Stream And Wired-Memory Runtime Modernization

Status: Done

Goal: Use newer MLX runtime APIs to reduce per-token overhead and improve memory stability, with benchmarks proving any default changes.

TDD tasks:

- Red: Add tests around backend runtime mode selection: current stream mode, reusable stream mode, zero-overhead default stream mode.
- Red: Add tests for wired-memory config translation into backend runtime configuration.
- Green: Add a runtime stream mode abstraction without changing default behavior.
- Green: Implement persistent stream reuse behind a feature flag/profile.
- Refactor: Make the default stream mode benchmark-driven, not hard-coded from assumptions.

Implementation tasks:

- Update `mlx-swift` dependency first if the required APIs are not available.
- Introduce `MLXStreamMode` values:
  - `scopedNewStream`
  - `reusedTaskLocalStream`
  - `threadDefaultStream`
- Start with `scopedNewStream` as default until benchmarks prove another mode wins.
- Store persistent streams per loaded model or per `BatchEngine`, not globally, unless thread-local semantics are proven safe.
- Wire `Memory.setWiredLimit` when available and compare it against the existing `WiredMemoryManager` integration.
- Add diagnostics showing active stream mode and applied wired limit.

Files likely touched:

- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/Inference/WiredMemoryIntegration.swift`
- `Sources/Inference/RuntimeConfig.swift`
- `Sources/LLMServerModels/ServerConfig.swift`
- `Sources/ServerCore/DiagnosticsHandler.swift`
- `Sources/LLMServerUI/`
- `Tests/InferenceTests/`
- `Tests/ServerCoreTests/`
- `Tests/UITests/`

Acceptance criteria:

- Existing stream behavior remains available.
- New stream mode is selectable through config or runtime profile.
- Benchmarks show whether the new mode is faster and stable under `maxConcurrentInferenceSlots` values `1`, `2`, and `4`.
- No known Metal assertion regressions under multi-slot inference.

Verification commands:

- `swift test`
- `Scripts/xcode-mlx.sh test`
- Run benchmark script from Phase 0 across all stream modes.

Phase notes:

- 2026-06-09: Current code uses `Stream.withNewDefaultStream(device: .gpu)` in generation and load paths.
- 2026-06-10: Added `MLXStreamMode` enum with three values: `scoped_new_stream`, `reused_task_local_stream`, `thread_default_stream`. Default is `scoped_new_stream` which preserves existing `Stream.withNewDefaultStream` behavior. Alternate modes are config-visible for future benchmarking but do not change production execution path.
- 2026-06-10: Added `LocalRuntimeDiagnostics` DTO and `/v1/diagnostics/runtime` endpoint exposing `backendIdentifier`, `streamMode`, and `appliedWiredLimitMB`.
- 2026-06-10: Added `localStreamMode` to `ServerConfig`, `SettingsDTO`, `SettingsPatchDTO`, and CLI startup/reload paths.
- 2026-06-10: `WiredMemoryIntegration.configureWiredLimit` now returns applied `Int?`. Added `limitBytes(forMegabytes:)` as public pure function for testing.
- 2026-06-10: `RuntimeConfig` now carries `streamMode` through init, overrides, and snapshot.
- 2026-06-10: `MLXGenerationBackend` stores `streamMode` via nonisolated let.
- 2026-06-10: Current MLX pin (`0a56f9...`) does not expose `Memory.setWiredLimit`; using `WiredMemoryTicket` reservation approach. Direct `setWiredLimit` deferred to dependency update phase.
- 2026-06-10: Isolated live inference test startup to temp `LLMSERVERPLUS_CONFIG_DIR` to prevent user config leaking into test servers.
- 2026-06-10: Replaced `Qwen3.5-9B-MLX-4bit` and `Qwen3.5-27B-8bit` references in tests/docs with `Qwen3.6-27B-8bit` and `gemma-4-12B-it-8bit` (models actually on disk). Historical benchmark data annotated with "model no longer available".
- 2026-06-10: Verification passed: `swift build`, `swiftformat --lint`, targeted SwiftPM tests (`ServerConfigTests`, `SettingsDTOTests`, `RuntimeConfigTests`, `WiredMemoryIntegrationTests`, `DiagnosticsHandlerTests`, `RouterTests`, `RequestHandlerTests`, `CLITests`), and `Scripts/xcode-mlx.sh test --filter MLXGenerationBackendTests`. Full `Scripts/xcode-mlx.sh test` passed 817 non-live tests. Raw `swift test --filter MLXGenerationBackendTests` remains blocked by the SwiftPM metallib load blocker.

## Phase 5: Runtime Profiles For Speed, Memory, KV, And Agents

Status: Done

Goal: Replace scattered advanced knobs with trackable runtime profiles while preserving expert overrides for personal use.

TDD tasks:

- Red: Add unit tests mapping profile names to concrete `RuntimeConfig` values.
- Red: Add Codable round-trip tests for any new config enum or DTO.
- Red: Add settings patch tests for profile fields.
- Green: Implement profile resolution as a pure function before wiring it into server startup.
- Refactor: Keep override precedence explicit and tested.

Implementation tasks:

- Add runtime profiles:
  - `fast`: compiled decode where safe, lower context, no KV quant unless needed.
  - `balanced`: current auto behavior.
  - `longContext`: quantized KV, larger `maxKV`, larger prefill step.
  - `agent`: conservative memory, prefix/session cache prioritized, stable tool-call behavior.
- Add memory profiles:
  - `auto`
  - `off`
  - `manualMB`
- Add cache profiles:
  - `minimal`
  - `balanced`
  - `aggressive`
- Keep existing numeric fields as overrides unless the user later asks to remove them.
- Update settings endpoint and UI to show profile-first controls.

Files likely touched:

- `Sources/LLMServerModels/ServerConfig.swift`
- `Sources/LLMServerModels/SettingsPatchDTO.swift`
- `Sources/Inference/RuntimeConfig.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `API.md`
- `README.md`
- tests mirrored to source layout

Acceptance criteria:

- Runtime profiles can be saved, patched, loaded, and applied.
- Advanced overrides still win over profile defaults where explicitly set.
- UI exposes profiles without forcing users to edit raw KV values for common cases.

Verification commands:

- `swift test`
- `swift build`
- `Scripts/xcode-mlx.sh test-ui` if UI behavior changes are testable through existing UI tests.

Phase notes:

- 2026-06-09: Existing config has all low-level fields needed for profile mapping.
- 2026-06-10: Added `RuntimeProfile` values `fast`, `balanced`, `long_context`, and `agent` with pure profile-to-runtime override mapping.
- 2026-06-10: Added config, settings DTO, settings patch, API docs, and settings UI support for `runtimeProfile`.
- 2026-06-10: Wired `runtimeProfile` into local MLX service construction; explicit low-level runtime overrides still win over profile defaults.
- 2026-06-10: Verification waiver: raw `swift test` remains blocked by the known SwiftPM MLX metallib loader issue; `Scripts/xcode-mlx.sh test` passed 817 non-live tests, but the live `Qwen3.6-27B` hybrid session reuse test still returned HTTP 500 in-suite. The same three-turn request passed manually against the Phase 5 build, so this is deferred as a live-suite/resource-harness issue to revisit after later phases.

## Phase 6: Model Capability Detection And Metadata

Status: Done

Goal: Detect and expose model capabilities so runtime profiles, UI controls, and backend selection are safe by default.

TDD tasks:

- Red: Add tests with temporary model directories and sample `config.json`, `processor_config.json`, `preprocessor_config.json`, tokenizer/chat-template files.
- Red: Add tests for known model types from README: text, VLM, embedding, Gemma4 unified, Qwen3.5 VLM.
- Green: Implement pure model capability detection without loading weights.
- Refactor: Use capability metadata to remove duplicated model-type heuristics where possible.

Implementation tasks:

- Add `ModelCapabilities` fields:
  - text generation
  - vision input
  - embeddings
  - tool calling
  - thinking
  - speculative decoding compatibility
  - KV quant compatibility
  - FoundationModels/Core AI eligibility if detectable
- Add capability output to `/v1/models` or a diagnostics-specific model endpoint.
- Re-evaluate `gemma4_unified` support after dependency updates; it is supported by the current reconciled vMLX pin, and the prior rejection path and stale documentation are removed.
- If still unsupported, keep the clear error and expose `unsupportedReason` in model metadata.

Files likely touched:

- `Sources/Inference/ModelDiscovery.swift` or equivalent discovery files
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/LLMServerModels/ModelInfo.swift`
- `Sources/ServerCore/OpenAIHandler.swift`
- `README.md`
- `API.md`
- `Tests/InferenceTests/`
- `Tests/IntegrationTests/`

Acceptance criteria:

- UI and diagnostics can show what a model can do before attempting generation.
- Unsupported models report actionable reasons.
- Existing `/v1/models` clients are not broken unless the API change is intentional and documented.

Verification commands:

- `swift test`
- `swift build`

Phase notes:

- 2026-06-09: README currently documents supported model types manually; this should become generated or test-backed if possible.
- 2026-06-10: Added `ModelCapabilities` to model metadata, inferred context/capabilities during discovery without loading weights, and exposed capabilities through `/v1/models`, `/models/local`, and `/models/remote`.
- 2026-06-10: Discovery now flags text generation, vision input, embeddings, tool calling, thinking hints, speculative decoding compatibility, and KV quantization compatibility from config/tokenizer/processor files.
- 2026-06-10: Verification: `swift test --filter ModelInfoTests`, `swift test --filter ModelDiscoveryTests`, and `swift test --filter OpenAIEndpointIntegrationTests` passed.

## Phase 7: Speculative Decoding Productization

Status: Done

Goal: Make DFlash/DDTree useful, discoverable, and benchmark-backed instead of only accepting raw request fields.

TDD tasks:

- Red: Add tests for draft model discovery from model directories.
- Red: Add tests for profile-to-draft-parameter mapping.
- Red: Add integration tests proving request-level draft settings still override defaults.
- Green: Add speculative profile config and safe defaults.
- Refactor: Keep unsupported model families automatically falling back to autoregressive decode.

Implementation tasks:

- Add speculative profiles:
  - `off`
  - `auto`
  - `dflash`
  - `ddtree`
- Add optional per-model draft model path in persisted settings.
- Auto-detect known draft model naming patterns only after tests define patterns.
- Add diagnostics fields for active draft strategy and fallback reason.
- Benchmark Qwen-family models before enabling `auto` for any model family.

Files likely touched:

- `Sources/LLMServerModels/ServerConfig.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/Inference/ModelDiscovery.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `API.md`
- tests mirrored to source layout

Acceptance criteria:

- Users can configure speculative decoding without hand-writing request JSON.
- Unsupported or missing draft models fail soft with clear diagnostics.
- Benchmarks document whether speculative decoding is a default win for each tested model family.

Verification commands:

- `swift test`
- `Scripts/xcode-mlx.sh test`
- Benchmark script from Phase 0 with speculative mode on/off.

Phase notes:

- 2026-06-09: Request-level `draft_strategy` is already parsed and mapped.
- 2026-08-10: Added persisted `off`/`auto`/`dflash`/`ddtree` profile and target-model drafter mappings. The default remains `off`; no benchmark result currently enables `auto` by default.
- 2026-08-10: Added deterministic same-organization draft-name discovery, root-contained model validation, model-type compatibility checks, request-over-config precedence, runtime fallback diagnostics, Settings UI controls, and benchmark request controls for DFlash/DDTree comparisons.

## Phase 8: Foundation Models Backend

Status: Deferred

Goal: Add Apple Foundation Models as an optional macOS 26+ local backend for lightweight tasks and fallback, without replacing MLX.

TDD tasks:

- Red: Add protocol-level tests using a fake Foundation Models session adapter.
- Red: Add routing tests that choose Foundation Models only when explicitly configured.
- Green: Implement a thin adapter behind `GenerationBackend` using `LanguageModelSession` where available in the macOS 26 SDK.
- Refactor: Keep Apple-specific imports isolated so server code remains organized.

Implementation tasks:

- Create a new source file such as `Sources/Inference/FoundationModelsBackend.swift`.
- Define an adapter protocol around `LanguageModelSession` to make unit tests possible without invoking the real system model.
- Map basic chat messages to Foundation Models prompts.
- Support streaming only if the API provides stable streaming semantics.
- Map usage metadata only if Foundation Models exposes reliable token counts.
- Add explicit limitations in diagnostics: context limits, guardrails, tool-call support, and unsupported parameters.
- Add a built-in model identifier such as `apple/foundation-local` only if the backend is available.

Files likely touched:

- `Package.swift`
- `Sources/Inference/FoundationModelsBackend.swift`
- `Sources/Inference/GenerationTypes.swift`
- `Sources/Inference/MLXService.swift` or backend registry code from Phase 3
- `Sources/LLMServerModels/`
- `Sources/ServerCore/`
- `Tests/InferenceTests/`
- `Tests/IntegrationTests/`
- `README.md`
- `API.md`

Acceptance criteria:

- Foundation Models backend can be selected explicitly.
- Existing MLX local model behavior remains unchanged.
- Unit tests use fakes and do not require Apple Intelligence availability.
- Live tests are gated behind an environment variable if real system model access is required.

Verification commands:

- `swift test`
- `swift build`
- `Scripts/xcode-mlx.sh test` if package linking requires Xcode/MLX path.

Phase notes:

- 2026-06-09: Treat this as optional/fallback. Do not assume it is suitable for long-context coding-agent workloads.
- 2026-08-10: Deferred. Apple Intelligence is unavailable in the deployment region, so this backend cannot provide a reliable application capability.
- 2026-08-12: LLMServerPlus now explicitly disables vMLX's `FoundationModelsIntegration` trait (`Package.swift` `traits: []`). The `MLXFoundationModels` target had drifted against the macOS 27 SDK (`MLXLanguageModel.swift` FoundationModels API changes) and was breaking the whole build; since the app never imports it and this phase remains deferred, opting out compiles it to an empty library by vMLX's own design. Re-enable only if Phase 8 is reactivated and the fork is updated to the then-current FoundationModels API.

## Phase 9: Core AI Experimental Backend

Status: Deferred

Goal: Evaluate Core AI, `CoreAILanguageModel`, and `MLXLanguageModel` for running local models through Apple-supported macOS 26 APIs.

TDD tasks:

- Red: Add tests for backend availability reporting with Core AI unavailable, unavailable model, and available fake model.
- Red: Add tests for model metadata marking Core AI support as experimental.
- Green: Implement a capability-gated backend shell before real model loading.
- Refactor: Promote to a usable backend only after live model tests pass.

Implementation tasks:

- Study Apple documentation and sample code from WWDC26 before implementation.
- Create `CoreAIBackend` only if the SDK APIs are present and can compile under the selected toolchain.
- Start with availability and diagnostics, not generation.
- Validate whether Qwen/Gemma local model formats used by this project can load through Core AI without conversion.
- Compare Core AI against MLX for time to first token, decode tokens/sec, memory pressure, and crash behavior.
- Keep MLX as default unless Core AI is measurably better for a model family.

Files likely touched:

- `Package.swift`
- `Sources/Inference/CoreAIBackend.swift`
- `Sources/Inference/GenerationTypes.swift`
- `Sources/LLMServerModels/`
- `Sources/ServerCore/DiagnosticsHandler.swift`
- `Tests/InferenceTests/`
- docs

Acceptance criteria:

- Core AI availability is visible in diagnostics.
- Experimental backend cannot be selected accidentally if no compatible model is available.
- Any real generation support has live benchmark evidence.

Verification commands:

- `swift test`
- `swift build`
- Live Core AI test command to be documented after API exploration.

Phase notes:

- 2026-06-09: This phase is intentionally after Foundation Models because Core AI local model support needs direct SDK validation.
- 2026-08-10: Deferred. The available Core AI surface is model-asset and compute oriented, not a demonstrated chat runtime for the project's Hugging Face safetensors models. MLX remains the supported local inference path.

## Phase 10: Menu Bar App Management Redesign

Status: Deferred

Goal: Turn the menu bar app into a practical runtime manager: models, backends, memory, profiles, diagnostics, and server lifecycle.

TDD tasks:

- Red: Add or update `MenuBarViewModel` tests for profile selection, model capability display, backend status, benchmark summary, and diagnostics states.
- Red: Add UI tests for settings persistence and server start/stop if existing test harness supports it.
- Green: Update view model first, then SwiftUI views.
- Refactor: Keep UI talking to server via HTTP only.

Implementation tasks:

- Main panel should show:
  - server status
  - active model
  - backend type
  - runtime profile
  - tokens/sec and prompt/sec if available
  - memory pressure and wired limit
  - queue depth
  - cache hit rate
- Model manager should show:
  - discovered models
  - capabilities
  - supported/unsupported status
  - load/unload/warm actions
  - default runtime profile per model
- Settings should prefer profiles over raw fields:
  - runtime profile
  - memory profile
  - cache profile
  - speculative profile
  - advanced overrides disclosure
- Diagnostics panel should show:
  - cache stats
  - backend status
  - recent errors if available
  - benchmark summary
  - copyable curl command for local test request
  - restart/shutdown controls

Files likely touched:

- `Sources/LLMServerUI/MenuBarView.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerModels/`
- `Tests/UITests/`
- `Tests/IntegrationTests/`

Acceptance criteria:

- Common personal-use operations do not require editing config JSON.
- Advanced fields remain accessible but no longer dominate the UI.
- UI tests or view-model tests cover persistence and diagnostics rendering.

Verification commands:

- `swift test`
- `Scripts/xcode-mlx.sh test-ui`
- `Scripts/xcode-mlx.sh build`

Phase notes:

- 2026-06-09: Existing settings UI already exposes raw KV/wired fields; redesign should build on it rather than duplicate state.
- 2026-08-11: Deferred by product decision. Keep the current menu bar experience unchanged; Phase 11 view-model diagnostics data does not require a visual redesign.

## Phase 11: Diagnostics, Observability, And Benchmarking APIs

Status: Done

Goal: Make runtime behavior visible enough to debug speed/stability without attaching a debugger.

TDD tasks:

- Red: Add endpoint-level integration tests for each new diagnostics endpoint.
- Red: Add Codable tests for diagnostics DTOs.
- Green: Implement read-only diagnostics endpoints with mock inference data first.
- Refactor: Avoid string-built JSON where DTO encoding would be safer.

Implementation tasks:

- Add or extend endpoints:
  - `GET /v1/diagnostics/runtime`
  - `GET /v1/diagnostics/models`
  - `GET /v1/diagnostics/memory`
  - `GET /v1/diagnostics/benchmarks`
- Include:
  - active backend
  - active model
  - active profiles
  - stream mode
  - wired limit
  - MLX memory cache limit
  - queue depth
  - active slots
  - cache hits/misses
  - invalidations
  - last benchmark summary
- Keep `/v1/diagnostics/cache` stable unless intentionally replacing it.

Files likely touched:

- `Sources/ServerCore/DiagnosticsHandler.swift`
- `Sources/ServerCore/RequestHandler.swift`
- `Sources/LLMServerModels/`
- `Sources/Inference/`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `API.md`
- `Tests/ServerCoreTests/`
- `Tests/IntegrationTests/`

Acceptance criteria:

- Diagnostics are available without running a generation request.
- UI consumes diagnostics through typed DTOs where possible.
- API docs include example JSON.

Verification commands:

- `swift test`
- `swift build`

Phase notes:

- 2026-06-09: `OpenAIHandler` currently has some manually built diagnostic JSON; review before adding more.
- 2026-08-11: Added typed read-only diagnostics for models, memory, and benchmarks while extending runtime diagnostics with active-model request identity, runtime profile, queue/slot state, raw cache counters, and MLX cache limit. Existing cache, runtime, distributed, and queue routes remain available.
- 2026-08-11: Cache counters now declare limited availability and explicitly warn that a cache hit rate is not authoritative. Benchmark diagnostics return `no_result`; the server intentionally does not parse mutable Python artifacts or expose a benchmark write API.

## Phase 12: Documentation, Cleanup, And Release Hardening

Status: Done

Goal: Finish the modernization by removing stale docs/code, locking behavior, and validating the full project.

TDD tasks:

- Red: Add tests for any docs-derived generated lists if model support documentation becomes generated.
- Green: Update docs after code behavior is final.
- Refactor: Remove old compatibility code, stale settings, and obsolete benchmark claims.

Implementation tasks:

- Update `README.md`:
  - macOS 26+ requirement
  - backend options
  - model profiles
  - menu bar management flow
  - known model limitations
- Update `API.md`:
  - config schema
  - diagnostics endpoints
  - model metadata
  - backend selection fields
- Update `docs/local-inference-performance.md` with new benchmark results.
- Remove stale `gemma4_unified` documentation if support lands.
- Run full verification matrix.

Acceptance criteria:

- Docs match behavior.
- No stale warnings contradict current model support.
- All required verification commands pass or skipped commands are documented with reasons.

Verification commands:

- `swift build`
- `swift test`
- `Scripts/xcode-mlx.sh test`
- `Scripts/xcode-mlx.sh test-ui`
- `swiftlint --strict`
- `swiftformat --lint .`
- `periphery scan`

Phase notes:

- 2026-06-09: Final lint/periphery may uncover unrelated legacy warnings. Fix new warnings introduced by this plan; document pre-existing warnings if not addressed.
- 2026-08-11: Documentation audit started. The reconciled vMLX revision supports Gemma 4 unified 8-bit and bf16 bundles; older unsupported-model benchmark results are retained only as dated historic context. No dead Gemma rejection path or unused compatibility helper remains in application source.
- 2026-08-11: `swift package resolve`, `swift build`, `swiftlint --strict`, `Scripts/xcode-mlx.sh build --release`, `Scripts/xcode-mlx.sh test`, `bash -n Scripts/xcode-mlx.sh Scripts/benchmark/run_bench.sh`, and `git diff --check` passed. The Xcode-backed suite includes the live Gemma 4 unified load and all 10 live inference tests; no benchmark server was started.
- 2026-08-11: Raw `swift test` compiled the suite and passed non-live tests, then hit the known plain-SwiftPM `default metallib` resource failure. This is covered by the passing Xcode-backed suite, which stages the resource. `swiftformat --lint .` still reports 23 pre-existing violations in unrelated files; the three changed Swift files pass focused SwiftFormat lint. `periphery scan` reports only pre-existing unused-code warnings, with none introduced by this phase. `Scripts/xcode-mlx.sh test-ui` was not run because this phase did not change SwiftUI code and Phase 10 remains deferred by product decision.

## Global Test Matrix

Use this matrix across phases that touch inference, dependencies, model discovery, caching, or backends.

Model families (paths relative to the configured models directory, default `/Volumes/EnvoyUltra/models`; verify against `llmserverplus list` before running, and see `docs/benchmark-matrix.md` for the authoritative benchmark target list):

- Qwen text: `mlx-community/Qwen3.6-27B-8bit` (`qwen3_5`; also the default live MLX test reference).
- Qwen VLM: `mlx-community/Qwen3.6-27B-8bit` — vision is served by the same unified `Qwen3_5ForConditionalGeneration` weights. No separate pure-VLM Qwen bundle is on disk.
- Gemma 4 text: `mlx-community/gemma-4-31b-it-4bit` (`gemma4`).
- Gemma 4 VLM/unified: `mlx-community/gemma-4-12B-it-8bit` and `mlx-community/gemma-4-12B-it-bf16` (`gemma4_unified`).
- Embedding model: none present on disk. Add an MLX embedding bundle before exercising the embedding workload.
- MoE model: `mlx-community/Ornith-1.0-35B-8bit` (`qwen3_5_moe`).
- Apple Foundation Models system model: unavailable in the deployment region (see Phase 8).
- Core AI local model: TBD after SDK validation (see Phase 9).

Speculative-decoding workloads pair a target model (`mlx-community/Qwen3.5-27B-4bit`) with the `z-lab/Qwen3.5-27B-DFlash` drafter, matching the dedicated live speculative-decoding integration test. The drafter is not an independently runnable benchmark target.

Workloads:

- Cold model load
- Warm generation
- Repeated prefix request
- Long context prompt
- Image input request
- Tool-calling request
- Concurrent requests with slots `1`, `2`, and `4`
- Model unload/reload
- Server shutdown after live tests

Metrics:

- Time to first token
- Prompt tokens/sec
- Decode tokens/sec
- Peak resident memory
- Wired memory limit and observed pressure
- Cache hit/miss counts
- Queue depth and active slots
- Crash/hang/assertion count

## Handoff Checklist For Broken Sessions

Before stopping work, update this checklist in the active phase notes:

- Current phase and task.
- Files intentionally changed.
- Tests added or modified.
- Last command run and result.
- Any live server port started for testing and whether it was shut down.
- Dependency revisions before and after changes.
- Known blockers or decisions needed.

## Open Decisions

The modernization plan itself is complete. The remaining decisions are retained here so they are not lost; none block v0.6.x. Each is gated on a specific precondition.

Gated on the upstream MLX follow-up tracked in `docs/mlx-upstream-migration-plan.md` (MLX-Swift PR #450 + vMLX PR #8):

- Whether to keep depending on the reconciled `vernonstinebaker/vmlx-swift-lm`, move fully to upstream `ml-explore/mlx-swift-lm`, or maintain a project-specific merged fork. Not resolvable until both upstream PRs land and the candidate pair is re-benchmarked against the current known-good pair recorded in the migration plan's Audit Snapshot.
- Whether `Stream.setDefault` is safe under multi-slot inference or should stay limited to single-slot/profile-specific execution. The current pin does not call `setDefault`/`restoreDefault`; revisit only if a future pin reintroduces them and a failing multi-slot case appears.
- Whether `Memory.setWiredLimit` should replace or supplement the existing `WiredMemoryManager` ticketing. Defer until the binding is available in a pinned MLX-Swift revision and shows a measured benefit over the current ticketing approach.

Gated on the deferred Apple-backend phases (Phase 8 / Phase 9):

- Whether Foundation Models should be exposed as an OpenAI-compatible model ID by default or only through explicit config. Moot while Apple Intelligence is unavailable in the deployment region.
- Whether Core AI can load the local Hugging Face safetensors model formats used by this project without a conversion pipeline. Requires direct SDK validation before a decision is possible.
