# MLX Upstream Migration Plan

This is the execution record for moving the low-level MLX stack away from
Osaurus-specific MLX/MLX-Swift revisions while retaining vMLX as the
high-level inference engine. It is intentionally independent of a single
agent session.

Update this document in the same change set as each phase. A new agent must
read this file, `AGENTS.md`, the current `Package.swift`, `Package.resolved`,
and `git status --short` before taking any action.

## Operating Rules

- Set one phase to `In Progress` before editing. Set it to `Done` only after
  its exit criteria and required checks are recorded below.
- Add a dated entry under the phase for every changed revision, failed check,
  benchmark result, compatibility decision, or external pull request.
- Preserve unrelated worktree changes, including untracked `.zcode/`.
- Never hand-edit `Package.resolved`; use `swift package resolve`.
- For implementation work, write the specified test first, run it, and record
  the expected failure before adding production code. Do not claim a red step
  where a pre-existing fallback makes the test pass.
- Live Metal failures can be timing-dependent. Deterministic unit or package
  contract tests are the TDD gate; the live-Metal suite is the required
  hardware regression gate.
- Do not delete the published fallback branches until the migration is merged,
  deployed, and has a recorded rollback replacement.
- Keep each external dependency repository in its own branch and pull request.
  Do not combine MLX-Swift, vMLX, and application changes in one review.

## Scope And Non-Goals

In scope:

- Use current `ml-explore/mlx` through a current `ml-explore/mlx-swift` base.
- Add the missing MLX-Swift binding for merged MLX PR #3578.
- Retain `osaurus-ai/vmlx-swift-lm` as the inference engine, while moving its
  low-level and template/tokenizer dependencies to canonical upstream sources.
- Preserve multi-slot batching while serializing only operations that use
  shared thread-unsafe streams.
- Normalize direct Jinja and Transformers dependencies to Hugging Face.

Out of scope:

- Replacing vMLX with a different inference engine.
- Porting all vMLX features to an upstream project.
- Preserving Osaurus-only MLX debugging hooks, stream APIs, or Metal lifetime
  workarounds without a reproducible failing case on upstream.
- Repository-wide SwiftFormat or Periphery cleanup unrelated to this migration.

## Dependency Model

Target graph:

```text
LLMServerPlus
  -> huggingface/swift-jinja
  -> huggingface/swift-transformers
  -> vMLX compatibility branch from osaurus-ai/vmlx-swift-lm
      -> MLX-Swift compatibility branch from ml-explore/mlx-swift
          -> current ml-explore/mlx
```

The application does not directly declare MLX core. MLX core is vendored by
MLX-Swift, so an MLX core revision changes only through the selected
MLX-Swift revision.

## Audit Snapshot

Last audited: 2026-09-12.

Current committed application dependencies:

| Package | Committed source | Committed revision or version | Role |
| --- | --- | --- | --- |
| MLX-Swift | `ml-explore/mlx-swift` | `from: 0.31.4`; lock file resolves `0.31.6` at `0bb916c67f4b9e5c682cbe02a42c701c93ab5021` | Official low-level binding |
| vMLX | `vernonstinebaker/vmlx-swift-lm` | `1a0d059e1693d3062180e060d239941520275c35` | Packed-stateful BatchEngine decode on top of `9e80b75` / `llmserverplus/2026-08-17-upstream-sync`; mlx-swift-lm main through 2026-08-14 plus BatchEngine, DFlash/DDTree, qwen3_5-family MTP, thinking budgets, rejected tool-call events, video UserInput, Muse Glimmer, and Nemotron Lightning |
| Transformers | `huggingface/swift-transformers` | `c21fdcde390313a6d98d8e33a346f2c3486c3ab0` (1.3.4, resolved 2026-09-12) | Tokenizers |
| Jinja | `huggingface/swift-jinja` | `12ea4955e380dae6b0cd98299effe48c7fe584fc` (2.5.0, resolved 2026-09-12) | Chat-template parsing |

Current known-good and rollback dependency pairs:

| Pair | MLX-Swift | vMLX | Purpose |
| --- | --- | --- |
| Current known good | Official `ml-explore/mlx-swift` `from: 0.31.4`; resolved `0.31.6` / `0bb916c67f4b9e5c682cbe02a42c701c93ab5021` | `vernonstinebaker/vmlx-swift-lm` `1a0d059e1693d3062180e060d239941520275c35` | Packed-stateful decode trial on `fix/batchengine-packed-stateful-decode`; 1.75× C/A vs serial `decodeStateful` on Qwen 3.8-27B-4bit |
| Rollback | Official `ml-explore/mlx-swift` `from: 0.31.4`; resolved `0.31.6` / `0bb916c67f4b9e5c682cbe02a42c701c93ab5021` | `vernonstinebaker/vmlx-swift-lm` `9e80b75d51707b4db0b532d5116bab88306dfa7c` | Prior validated pin on `llmserverplus/2026-08-17-upstream-sync` |

Important audit facts:

- 2026-09-12 recheck: MLX-Swift PR #450 merged upstream 2026-09-01
  (`ab924c82`, vendored MLX v0.32.2) but no tagged release contains it
  (latest remains 0.31.6). vMLX PR #8 was re-pointed at official
  `ml-explore/mlx-swift` `ea8a17969` the same day (head `abfc442`); its
  prior fork pin's three unique commits were pre-merge versions of PR #450.
  Reconciliation branch `vernonstinebaker/vmlx-swift-lm`
  `llmserverplus/2026-09-upstream-sync` `8616f2e` = the `1a0d059` packing
  line + mlx-swift-lm main through 2026-09-11 (`604fae7`) + PR #8's MLX
  advance (cherry-picked `23a011a`, adapted: official pin, distributed and
  shim targets stay dropped, PR #8's batch-execution serialization
  intentionally not taken). LLMServerPlus `main` merged the pair on
  2026-09-13 (`19702c4`): mlx-swift `ea8a17969` + vMLX `8616f2e` (traits
  opt-out kept), passing `swift build`, `swift test` (302/302),
  `swiftlint --strict`, `swiftformat --lint`, and
  `Scripts/xcode-mlx.sh test` (302/302 + 10/10 live including
  `MetalStreamOwnershipTests`) on the merged tree. The remote fork branch
  `llmserverplus/2026-09-upstream-sync` is load-bearing (pinned by
  `main`) and must never be deleted or force-pushed. vMLX PR #8 was closed
  unmerged 2026-09-13 — the `osaurus-ai/vmlx-swift-lm` repo is inactive
  and no longer tracked; its content is fully integrated. Non-MLX ranged
  dependencies were also refreshed on `main`
  (swift-nio 2.102.0, swift-huggingface 0.10.1, swift-transformers 1.3.4,
  swift-jinja 2.5.0, SwiftLintPlugins 0.65.1, SwiftFormat 0.63.0).
- MLX PR #3578, `new_thread_unsafe_stream`, is merged upstream. Do not submit
  another MLX core PR for that API.
- The current application uses official MLX-Swift rather than the prior
  compatibility binding.
- The original Osaurus MLX-Swift revision contained custom stream APIs and
  Metal workarounds. Neither LLMServerPlus nor the audited vMLX source called
  its `Stream.runWith`, `setDefault`, or `restoreDefault` APIs.
- The Osaurus Jinja-only parser fix for binary expressions in `for` iterables
  was merged upstream as `huggingface/swift-jinja` PR #59 and released in
  2.3.6. Upstream 2.4.2 contains it.
- `osaurus-ai/swift-transformers` `main` has no unique commits over its merge
  base and is 11 commits behind Hugging Face upstream. Upstream 1.3.3 is the
  first preferred version for this migration.
- `Package.resolved` currently resolves Jinja from Hugging Face even though
  `Package.swift` names the Osaurus URL. This must be made deterministic.
- LLMServerPlus imports `Jinja` in `GenerationTypes.swift` and `Tokenizers` in
  `MLXGenerationBackend.swift` and `MLXService.swift`; both must remain direct
  package dependencies.
- LLMServerPlus depends on vMLX products `MLXLLM`, `MLXVLM`, `MLXLMCommon`,
  `MLXEmbedders`, and `MLXHuggingFace`. Replacing vMLX is not part of this
  plan.
- LLMServerPlus opts out of vMLX's default-enabled `FoundationModelsIntegration`
  trait (`Package.swift` `traits: []`, set 2026-08-12). The deferred
  `MLXFoundationModels` target had drifted against the macOS 27 SDK
  (`MLXLanguageModel.swift:565,718`) and was breaking the whole build; with the
  trait disabled it compiles to an empty library by vMLX's own design. This is a
  consumer-side directive, not a fork change, and does not alter `Package.resolved`.
- Existing dependency-surface coverage is in
  `Tests/InferenceTests/VMLXSurfaceAuditTests.swift`.
- Existing real-Metal two-slot coverage is in
  `Tests/InferenceTests/MetalStreamOwnershipTests.swift` and is enabled by
  `Scripts/xcode-mlx.sh test`, which defaults to the documented local test
  model and accepts `LLM_MODELS_DIR` or `LLMSERVERPLUS_TEST_MODEL_PATH`
  overrides.
- Existing Jinja conversion coverage is in
  `Tests/InferenceTests/JinjaConversionTests.swift`; it does not yet render a
  real binary-expression chat-template loop.

## Verification Baseline

Last successful checks against the temporary fallback integration on
2026-08-08:

- `swift build`
- `swift test`
- `swiftlint --strict`
- `Scripts/xcode-mlx.sh test`
- `git diff --check`

Known baseline limitations:

- `swiftformat --lint .` fails on pre-existing formatting violations across
  unrelated files. Run focused formatting lint on every changed Swift file and
  record the repository-wide failure count separately.
- `periphery scan` completes with pre-existing unused-code warnings. Review it
  for new migration-related warnings; do not treat existing warnings as proof
  of a migration failure.
- `swift build` can emit a SwiftPM dependency-planning warning for a mutated
  MLX bundle node. Record it if it persists, but distinguish it from a source
  warning.

## Phase Tracker

| Phase | Status | Owner | Last Updated | Goal |
| --- | --- | --- | --- | --- |
| 0 | Done | OpenCode | 2026-08-08 | Freeze evidence and establish migration contracts |
| 1 | Done | OpenCode | 2026-08-08 | Normalize Jinja and Transformers to Hugging Face |
| 2 | Done | OpenCode | 2026-08-09 | Build minimal upstream MLX-Swift stream binding |
| 3 | Done | OpenCode | 2026-08-09 | Build vMLX compatibility and execution coordination |
| 4 | Done | OpenCode | 2026-08-11 | Integrate the canonical stack into LLMServerPlus |
| 5 | Done | OpenCode | 2026-08-11 | Upstream, document, and retain rollback pins |

## Phase 0: Freeze Evidence And Contracts

Status: Done

Goal: Preserve a reproducible fallback before changing dependency topology and
add application-level tests that define required behavior independent of any
one fork.

### TDD Tasks

- Red: Extend `JinjaConversionTests` with the Mistral-style template fragment
  that iterates over `loop_messages + [{...}]`. It must render the expected
  output. With the currently resolved upstream Jinja 2.3.5, this should fail
  because the upstream fix first appeared in 2.3.6. Record the failure.
- Green: Do not change application production code in this phase. The test may
  remain failing until Phase 1.
- Refactor: Keep this test a small template fixture. Do not introduce a model
  download or an inference runtime requirement for parser behavior.
- Confirm existing `VMLXSurfaceAuditTests` still covers the products and
  feature surface the application requires. Add a focused assertion first if a
  required vMLX API is currently untested.
- Confirm existing `MetalStreamOwnershipTests` invokes a two-slot,
  preloaded backend and consumes both streams. Add a test before implementation
  only if its contract no longer exercises the bug boundary.

### Implementation Tasks

- Record exact output of `git status --short`, `git diff --stat`, and
  `git log --oneline -10` in the phase notes before altering dependencies.
- Record the `Package.resolved` revisions used by the fallback run.
- Record the model path and model identifier used by the live-Metal suite. Do
  not place a local absolute model path in a committed file.
- Run the focused parser test and the focused Metal test before any dependency
  change. If a test is skipped due to an environment gate, document the gate
  and run it through `Scripts/xcode-mlx.sh test` instead.

### Exit Criteria

- The Mistral binary-expression parser contract exists and has an observed
  baseline result.
- Existing vMLX surface and real-Metal tests are identified as retained
  contracts, not replaced by duplicate tests.
- Fallback revisions and live test model metadata are recorded.

### Commands

```bash
git status --short
git diff --stat
git log --oneline -10
swift test --filter JinjaConversionTests
Scripts/xcode-mlx.sh test --filter MetalStreamOwnershipTests
swift test --filter VMLXSurfaceAuditTests
```

### Notes

- 2026-08-08: Phase created. Existing fallback branches have been published
  but the LLMServerPlus integration remains uncommitted.
- 2026-08-08: Before the Phase 0 contract addition, `git status --short` was:

  ```text
   M .periphery.yml
   M Makefile
   M PLAN.md
   M Package.resolved
   M Package.swift
   M Scripts/xcode-mlx.sh
   M Sources/Inference/MLXGenerationBackend.swift
   M Sources/Inference/MLXService.swift
  ?? .zcode/
  ?? Sources/Inference/MLXInferenceStream.swift
  ?? Tests/InferenceTests/MetalStreamOwnershipTests.swift
  ?? docs/mlx-upstream-migration-plan.md
  ```

- 2026-08-08: Before the Phase 0 contract addition, `git diff --stat` was:

  ```text
   .periphery.yml                               |  5 ++++
   Makefile                                     |  1 +
   PLAN.md                                      |  4 +++
   Package.resolved                             | 22 +++++++--------
   Package.swift                                |  8 +++---
   Scripts/xcode-mlx.sh                         | 15 ++++++----
   Sources/Inference/MLXGenerationBackend.swift | 18 ++++++------
   Sources/Inference/MLXService.swift           | 42 +++++++++++++++-------------
   8 files changed, 66 insertions(+), 49 deletions(-)
  ```

- 2026-08-08: Before the Phase 0 contract addition, `git log --oneline -10`
  was:

  ```text
  f41967b5 docs: document mcp_allowed_hosts and the Host-header validation fix
  4bc48f0e fix: accept non-loopback Host headers on MCP proxy when server is exposed
  8aedd4df chore: bump swift-transformers to main HEAD, raise Jinja floor
  62713834 fix: percent-decode segment names in router extraction
  926ccd77 feat: expose model capabilities
  a76dfbf3 feat: add runtime profiles
  5bd8cbb7 feat: stream mode abstraction, runtime diagnostics, wired-limit conversion
  122b21d9 feat: expose generation backend identity
  78930695 build: require macOS 26
  4277a19d build: pin vmlx swift lm revision
  ```

- 2026-08-08: `Package.resolved` baseline pins fallback MLX-Swift
  `3953d588413a308a5bcda16b97a7ff3512878f15` and vMLX
  `621fd55f903e0e8efaf9403bd22b74fc01161024`; Jinja resolves to Hugging Face
  revision `0aeefadec459ce8e11a333769950fb86183aca43` at 2.3.5 and Transformers
  resolves to Osaurus revision `94a85cb126d7250333ae18a5c0d6f50f36d7093a`.
- 2026-08-08: Added the Mistral-style `loop_messages + [{...}]` rendering
  contract in `JinjaConversionTests`. The required red run,
  `swift test --filter JinjaConversionTests`, failed only that test with
  `.parser("Expected '%}' after for loop.. Got plus instead")` against Jinja
  2.3.5. This failure is intentional and is Phase 1's green target.
- 2026-08-08: `swift test --filter VMLXSurfaceAuditTests` passed all four
  retained vMLX product-surface tests.
- 2026-08-08: `Scripts/xcode-mlx.sh test --filter MetalStreamOwnershipTests`
  built successfully and reported the test passing, but no live request ran:
  `LLMSERVERPLUS_TEST_MODEL_PATH` was not set. The test's environment guard
  returned before model preload. No model path or identifier is available to
  record; run this contract with a configured test model before Phase 4 exit.

## Phase 1: Normalize Jinja And Transformers

Status: Done

Goal: Remove the stale Osaurus Jinja and Transformers dependency declarations
without changing LLMServerPlus API behavior.

### TDD Tasks

- Red: Run the new Mistral template test from Phase 0 against the old resolved
  dependency graph and record its expected parser failure.
- Green: Change dependencies so the test passes with
  `huggingface/swift-jinja` 2.4.2 or a later reviewed release.
- Green: Add a tokenizer regression only for a concrete behavior used by this
  application. Do not copy upstream tokenizer tests without an app-level
  contract.
- Refactor: Keep `Jinja` and `Tokenizers` as direct dependencies because the
  `Inference` target imports them. Eliminate mixed Hugging Face/Osaurus URLs
  for the same SwiftPM package identity.

### Implementation Tasks

- In the vMLX compatibility branch, replace Osaurus Jinja and Transformers
  package URLs with the Hugging Face upstream URLs. Use compatible explicit
  versions or revisions and record them.
- In LLMServerPlus, replace the direct Osaurus Jinja and Transformers entries
  with the same canonical sources selected by vMLX.
- Resolve packages and verify that each package identity appears once in
  `Package.resolved` at the intended canonical URL.
- Do not alter MLX or BatchEngine code in this phase.

### Exit Criteria

- `Package.swift` and the vMLX compatibility manifest use canonical Hugging
  Face Jinja and Transformers URLs.
- The lock file has no URL ambiguity for `jinja` or `swift-transformers`.
- Jinja conversion and tokenizer-dependent model-loading tests pass.

### Commands

```bash
swift package resolve
swift test --filter JinjaConversionTests
swift test --filter ModelDiscoveryTests
swift build
swift test
```

### Notes

- Add the exact selected Jinja and Transformers revisions here before marking
  this phase done.
- 2026-08-08: The required red parser result is recorded in Phase 0.
- 2026-08-08: In the clean vMLX compatibility worktree on
  `fix/thread-unsafe-stream`, replaced the Osaurus Jinja and Transformers
  declarations with `huggingface/swift-jinja` from 2.4.2 and
  `huggingface/swift-transformers` from 1.3.3. The Jinja product reference
  changed from the old `jinja` package identity to `swift-jinja`.
- 2026-08-08: vMLX `swift package resolve` selected Jinja 2.4.2 revision
  `7d0b8880ef8e567dd4e0089f8b99fb354129017c` and Transformers 1.3.3 revision
  `2fa33e1f5e7131a7fc64c28e6d161dcec0d24820` at canonical Hugging Face URLs.
- 2026-08-08: vMLX `swift build` passed. It emitted pre-existing unhandled-file,
  MLX C++17-extension, generated-metal-node, and source deprecation warnings;
  none were introduced by the manifest-only dependency change.
- 2026-08-08: Published vMLX commit
  `48344c6c69a66a5b2ef2ee0a81ace635dddd3f3f` to
  `vernonstinebaker/vmlx-swift-lm` branch `fix/thread-unsafe-stream` with
  commit message `build: use upstream Jinja and Transformers`.
- 2026-08-08: Updated LLMServerPlus to pin that vMLX revision, point direct
  Jinja and Transformers dependencies at the same canonical URLs, and use the
  `swift-jinja` package identity for the Jinja product.
- 2026-08-08: Removed the repository-local SwiftPM mirror from
  `.swiftpm/configuration/mirrors.json` with `swift package config
  unset-mirror --original https://github.com/huggingface/swift-jinja.git`.
  The obsolete mirror redirected canonical Jinja to Osaurus and made the
  migration unsatisfiable. This configuration file is ignored and is therefore
  not part of the committed source change.
- 2026-08-08: Recreated the stale solver output with `swift package resolve`.
  `Package.resolved` now contains exactly one `swift-jinja` pin at the
  Hugging Face URL, 2.4.2 revision
  `7d0b8880ef8e567dd4e0089f8b99fb354129017c`, and one
  `swift-transformers` pin at the Hugging Face URL, 1.3.3 revision
  `2fa33e1f5e7131a7fc64c28e6d161dcec0d24820`. Regeneration also selected
  newer compatible transitive and tool-plugin releases, including SwiftFormat
  0.62.1 and SwiftLintPlugins 0.65.0; all are recorded in the lock file.
- 2026-08-08: Xcode retained a stale local-package product build plan after
  the package identity change. `xcodebuild -resolvePackageDependencies` and
  `xcodebuild clean` against `.build-xcode` cleared it; do both after future
  local-package identity migrations before running `Scripts/xcode-mlx.sh`.
- 2026-08-08: Verification passed: `swift test --filter
  JinjaConversionTests`, `swift test`, `swift build`, `swiftlint --strict`,
  and `Scripts/xcode-mlx.sh test`. The MLX-aware run completed real local
  inference, streaming, session reuse, and stress tests.
- 2026-08-08: `swiftformat --lint .` still reports pre-existing formatting
  violations in 31 unrelated files; focused formatting of
  `JinjaConversionTests.swift` passes. `periphery scan` completed with the
  existing unused-code warnings and no Jinja/Transformers migration-specific
  warning.

## Phase 2: Minimal Upstream MLX-Swift Binding

Status: Done

Goal: Make MLX PR #3578 available in Swift without importing the unrelated
Osaurus MLX-Swift modifications.

Repository: create a new branch from current `ml-explore/mlx-swift` `main`.
Record the base SHA and branch URL below before editing.

### Required Public Contract

The final API name is subject to upstream review, but the tests must establish
these semantics:

- Swift can create an explicit thread-unsafe stream for CPU and GPU.
- Callers can scope both streams as default streams for synchronous and async
  operations.
- The scoped defaults resolve the intended stream for each device.
- Scope restoration occurs after normal return and after an error.
- The API does not claim to provide synchronization. Its documentation and
  tests must make caller-owned serialization explicit.

### TDD Tasks

- Red: Add MLX-Swift tests for the required public contract. They must fail to
  compile or fail because current upstream exposes neither the C bridge nor the
  Swift API.
- Green: Update the vendored MLX source to a revision containing merged MLX
  PR #3578, add the smallest C/C++ bridge, and add the Swift API required by
  the tests.
- Green: Add a regression for CPU/GPU scoped resolution. This prevents a
  static or task-local default from silently resolving both devices to one
  stream.
- Refactor: Do not port `Stream.runWith`, `setDefault`, `restoreDefault`, or
  Osaurus eval-lock changes. Remove any implementation detail not needed for
  the public contract.

### Implementation Tasks

- Start from current official MLX-Swift `main`, not from the temporary
  `vernonstinebaker/mlx-swift` branch.
- Update generated files and build manifest only as required by the selected
  upstream MLX revision. Record each generated-file regeneration command.
- Confirm the resulting package builds as a remote Xcode dependency. Check the
  status of upstream MLX-Swift PR #447 before relying on its CUDA plugin
  behavior for macOS consumers.
- Open an upstream MLX-Swift pull request containing only this binding and its
  tests. Reference MLX PR #3578.

### Exit Criteria

- MLX-Swift tests prove the stream contract.
- Its full package test suite and Xcode build pass.
- The branch has no Osaurus-only Metal tracing, allocation tracing, or
  `clear_library` workaround.
- An upstream MLX-Swift PR URL and exact head SHA are recorded.

### Commands

Run in the MLX-Swift worktree. Adapt target names to the checked-out project.

```bash
swift build
swift test
xcodebuild build-for-testing -scheme mlx-swift-Package -destination 'platform=macOS,arch=arm64'
```

### Notes

- Base SHA: `9a09a0388098ac2bc545932720cebbeee274f0f8`
- Branch: local `fix/thread-unsafe-stream-upstream` in the fresh
  `mlx-swift-phase2` worktree; not published.
- Selected MLX core SHA: `e2aa0d096a50ea2d08089613c4f53878264b22a3`,
  current upstream `main`, including merged MLX PR #3578 and MLX PR #4086.
- Selected MLX-C SHA: `fba4470b89073180056c9ea46c443051375f7399`.
- 2026-08-09: added the C bridge and Swift `Stream.threadUnsafe(_:)` plus
  synchronous and async per-device `Stream.withDefaultStreams(_:_:)` scopes.
  The scoped defaults cover CPU and GPU and restore after normal return and
  errors; callers remain responsible for serialization.
- 2026-08-09: ran `./tools/update-mlx.sh` after updating both submodules. The
  upstream core adds the FFT normalization argument and
  `steel_gemm_segmented_nax` generated source, so the generated sources,
  C header mirrors, generation target list, and behavior-preserving
  `MLX_FFT_NORM_BACKWARD` calls were updated together.
- 2026-08-09: after advancing core to `e2aa0d096a50ea2d08089613c4f53878264b22a3`,
  `swift test --filter LinalgTests/testQR`, `swift test --filter StreamTests`,
  and full `swift test` pass. MLX PR #4086 fixes the Xcode 27 libc++ debug
  hardening abort caused by the `Device` and `Stream` comparators not inducing
  a strict weak ordering.
- 2026-08-09: `xcodebuild build-for-testing -scheme mlx-swift-Package
  -destination 'platform=macOS,arch=arm64'` passes at the selected core SHA.
- 2026-08-09: MLX-Swift PR #450, `update for mlx v0.32.0`, already implements
  the thread-unsafe stream binding and related MLX-C/FFT update:
  https://github.com/ml-explore/mlx-swift/pull/450. Its head
  `a0fff05bee85d730d8d6dc9219ffa2ff5dee57ac` is based directly on current
  MLX-Swift `main` `9a09a0388098ac2bc545932720cebbeee274f0f8`.
- 2026-08-09: In an isolated checkout of PR #450, `swift test` compiled but
  aborted at `LinalgTests.testQR` under Xcode 27 until the PR's required
  `./tools/patch-mlx.sh` step applied `Source/Cmlx/mlx.patch`. With that
  documented step, full `swift test` passed 554 MLX tests and one Cmlx test;
  `xcodebuild build-for-testing -scheme mlx-swift-Package -destination
  'platform=macOS,arch=arm64'` also passed. Do not open a duplicate MLX-Swift
  PR; reconcile the local Phase 2 work with PR #450 before integration.
- 2026-08-09: Published temporary branch
  `vernonstinebaker/mlx-swift:fix/pr450-upstream-mlx` at `c03e7c0`. It starts
  from PR #450, advances MLX to
  `e2aa0d096a50ea2d08089613c4f53878264b22a3`, removes the patch script and
  patch file, and regenerates MLX-Swift sources. Its full `swift test` and
  Xcode `build-for-testing` pass without a consumer-side patch step.
- Local MLX-Swift PR: not opened; PR #450 is the upstream candidate.

## Phase 3: vMLX Compatibility And Coordination

Status: Done

Goal: Retain vMLX's high-level inference features while adopting the canonical
Jinja, Transformers, and MLX-Swift dependency paths and coordinating shared
thread-unsafe stream use.

Repository: branch from `osaurus-ai/vmlx-swift-lm` `main` at
`4546a5d720e7013adffdbddd728c6106e4f9e637` unless upstream has advanced.
Record the actual base SHA before editing.

### Required Behavioral Contract

- Multi-slot `BatchEngine` remains enabled; do not add a global request lock.
- Individual MLX scheduling and synchronization operations sharing unsafe
  streams are serialized.
- Separate requests can occupy multiple slots and make progress.
- The lock used by vMLX and LLMServerPlus is one coherent policy, not two
  unrelated locks that can permit overlapping unsafe work.
- vMLX continues to export all products used by LLMServerPlus:
  `MLXLLM`, `MLXVLM`, `MLXLMCommon`, `MLXEmbedders`, and `MLXHuggingFace`.

### TDD Tasks

- Red: Add a deterministic unit test around the coordinator or scheduling
  boundary that proves two scheduling operations do not enter the critical
  section simultaneously.
- Red: Add or extend a `BatchEngine` test that proves a two-slot configuration
  still admits two requests. The test must fail if implementation replaces
  batching with a request-lifetime global lock.
- Green: Implement the smallest coordinator and apply it only to unsafe MLX
  execution and synchronization sections.
- Green: Update vMLX's package manifest to canonical Hugging Face
  Jinja/Transformers and the Phase 2 MLX-Swift branch.
- Refactor: Keep the coordinator internal unless LLMServerPlus must share that
  exact instance. If public exposure is required, add an API-level test and
  document why separate app-level locks are unsafe.

### Implementation Tasks

- Confirm that current vMLX `main` and LLMServerPlus build with the Phase 2
  MLX-Swift API before changing scheduler behavior.
- Preserve cache coordination, embeddings, media containers, speculative
  decoding controls, and distributed targets covered by the existing surface
  audit.
- Do not bring in unrelated history from the temporary
  `vernonstinebaker/vmlx-swift-lm` branch. Recreate only reviewed changes from
  clean tests.
- Open an Osaurus vMLX pull request after Phase 2 has a stable branch SHA or
  upstream merge target. State the MLX-Swift dependency prerequisite clearly.

### Exit Criteria

- vMLX package tests pass with the Phase 2 MLX-Swift branch.
- Required product surface remains available.
- Deterministic coordination and multi-slot admission tests pass.
- A vMLX PR URL and exact head SHA are recorded.

### Commands

Run in the vMLX worktree. Adapt target names to the checked-out project.

```bash
swift package resolve
swift build
swift test
```

### Notes

- Base SHA: `4546a5d720e7013adffdbddd728c6106e4f9e637`
- Branch URL: https://github.com/vernonstinebaker/vmlx-swift-lm/tree/fix/thread-unsafe-stream
- MLX-Swift dependency SHA: `c03e7c0` on
  `vernonstinebaker/mlx-swift:fix/pr450-upstream-mlx`
- vMLX PR URL: https://github.com/osaurus-ai/vmlx-swift-lm/pull/8
- 2026-08-09: commit `23a011a` advances vMLX to the temporary MLX-Swift
  branch. It updates the distributed C bridge for MLX-C's out-parameter group
  ABI, moves Swift distributed handles behind the vMLX shim, and routes the
  JACCL capability probe through that shim so the opt-in JACCL test product
  links its implementation.
- 2026-08-09: `swift build`, the two-slot
  `BatchEngineIntegrationTests/testTwoConcurrentRequests`, and the seven
  opt-in size-one Group/collective tests pass.
- 2026-08-09: commit `976e263` updates `MLXMetalTestLock` for the current
  `.build/out/Products/Debug` test layout. Before the change, the lock could
  not find the bundled `default.metallib`; afterward its Metal-backed
  `fusedMatchesReference` Swift Testing case passes and creates the required
  colocated `mlx.metallib` alias.
- 2026-08-09: opened vMLX PR #8. Its upstream macOS workflow is restricted to
  `ml-explore/mlx-swift-lm`, so no check runs for the Osaurus repository.
- 2026-08-09: `swift test --skip-build --disable-swift-testing` passes all 396
  XCTest cases with 15 expected skips in 32 seconds. Swift Testing has no CLI
  worker-limit support; its DFlash, DDTree, SpecDec, and speculative-decoding
  suites pass individually but hang when selected together because they execute
  concurrently. This is a suite-wide test serialization issue, not a slow
  Phase 3 regression.
- 2026-08-09: Xcode's direct runner succeeds where the generated package scheme
  does not: `xcrun xctest .build/out/Products/Debug/MLXLMTests.xctest` completes
  802 Swift Testing cases in 46 seconds. It reports nine baseline issues in
  unchanged CacheCoordinator, Hy3 source-coverage, and MiniMax parser tests,
  plus ZAYA tests that require unavailable local bundles. The Phase 3 dependency,
  execution-coordination, distributed ABI, and Metal-bootstrap coverage passes.

## Phase 4: LLMServerPlus Integration

Status: Done

Goal: Use the canonical upstream stack in the application, preserve public API
behavior, and prove the real-Metal concurrency fix end to end.

### TDD Tasks

- Red: Run the Phase 0 Mistral template contract before resolving the new
  graph. It must remain green after Phase 1; any regression blocks this phase.
- Red: Run `VMLXSurfaceAuditTests` before changing application pins. Add a
  narrow test first for any additional API consumed by changed application
  code.
- Red: Preserve `MetalStreamOwnershipTests` as the live regression. Strengthen
  it first if the test no longer exercises repeated two-slot generation after
  a model has been preloaded.
- Green: Apply the smallest app changes required by the new MLX-Swift and
  vMLX APIs. Shared unsafe streams must cover generation, model load,
  embeddings, and explicit GPU synchronization.
- Refactor: Delete temporary compatibility helpers only when their behavior is
  fully represented by the upstream-compatible APIs and their tests remain
  green.

### Implementation Tasks

- Point direct Jinja and Transformers dependencies to the canonical Hugging
  Face sources selected in Phase 1.
- Point MLX-Swift and vMLX to the Phase 2 and Phase 3 branches by exact
  revision. Do not add a direct MLX core dependency.
- Resolve packages and inspect all changed lock-file entries. Unexpected
  unrelated package upgrades require a recorded decision before continuing.
- Ensure `MLXInferenceStream` uses the Phase 2 binding and the single
  Phase 3 coordination policy.
- Keep `maxConcurrentInferenceSlots` greater than one and preserve its
  existing batching tests.
- Keep the `xcode-mlx.sh` metallib staging/signing change if clean upstream
  MLX-Swift still requires it. Remove it only after an Xcode and live-inference
  test demonstrate it is obsolete.

### Exit Criteria

- The app no longer references Osaurus MLX-Swift, Osaurus MLX core, Osaurus
  Jinja, or Osaurus Transformers.
- vMLX remains the only retained Osaurus package, through its reviewed
  compatibility branch or upstream merge.
- Template, tokenizer, vMLX surface, normal package, and live-Metal tests
  pass.
- The two-slot live test completes both requests without Metal stream errors.

### Commands

Run sequentially because SwiftPM and Xcode builds share generated resources.

```bash
swift package resolve
swift build
swift test --filter JinjaConversionTests
swift test --filter VMLXSurfaceAuditTests
swift test
Scripts/xcode-mlx.sh test --filter MetalStreamOwnershipTests
Scripts/xcode-mlx.sh test
swiftlint --strict
swiftformat --lint Tests/InferenceTests/JinjaConversionTests.swift
swiftformat --lint Tests/InferenceTests/MetalStreamOwnershipTests.swift
git diff --check
periphery scan
```

### Notes

- Application branch: `main`
- MLX-Swift revision: `c03e7c0859f7e390064bd8ee2f613453509a0a5d`
- vMLX revision: `6477f0742b6deacdb52f0d71809b46d6b9666127`
- Jinja revision: `7d0b8880ef8e567dd4e0089f8b99fb354129017c`
- Transformers revision: `2fa33e1f5e7131a7fc64c28e6d161dcec0d24820`
- Live model identifier: `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`
- Live test result: `MetalStreamOwnershipTests` passed the two-request Metal test in 2.741 seconds using `/Volumes/EnvoyUltra/models/lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`.
- `Scripts/xcode-mlx.sh test` passed all 10 live-inference integration tests.
- 2026-08-09: after the test harness began supplying the documented model path,
  `Scripts/xcode-mlx.sh test --filter MetalStreamOwnershipTests` completed the
  real two-request Metal test without environment overrides in 1.915 seconds.
- 2026-08-09: direct application MLX-Swift and vMLX pins now match their
  transitive requirements. `swift build`, `swift test --filter
  JinjaConversionTests`, `swift test --filter VMLXSurfaceAuditTests`, and full
  `swift test` pass.
- `Package.resolved` adds `swift-argument-parser` 1.8.2 through the updated
  vMLX dependency graph; no unrelated direct dependency changed.
- 2026-08-11: The application now uses official MLX-Swift declared from 0.31.4
  (lock-file resolution 0.31.6 at `0bb916c67f4b9e5c682cbe02a42c701c93ab5021`)
  and published reconciled vMLX revision
  `983d12e070f00a7232182c40fb440c25a2b87134`. Gemma 4 unified 8-bit and bf16
  bundles load and complete local benchmark runs with this pair.

## Phase 5: Upstream, Document, And Retain Rollback Pins

Status: Done

Goal: Turn the temporary compatibility solution into reviewable upstream work,
make the dependency graph explainable, and retain a safe rollback path.

### TDD Tasks

- Red: Add documentation or package-resolution assertions only if the final
  dependency decision introduces behavior that can regress silently.
- Green: Update dependency documentation after the final revisions are known.
- Refactor: Remove only dead fallback code and stale comments proven obsolete
  by the new graph.

### Implementation Tasks

- Ensure the MLX-Swift PR contains only the Swift binding for merged MLX core
  behavior; no MLX core PR is needed.
- Ensure the vMLX PR contains only dependency normalization and the required
  scheduler coordination.
- Update this document's audit snapshot and `PLAN.md` only after final branch
  revisions are selected.
- Update `README.md` if the MLX build caveat or runtime prerequisites change.
- Record the final lock-file dependency graph, upstream PR URLs, and rollback
  revision pair in this document.
- Keep the existing published fallback branches until a released or reviewed
  replacement is in use. A rollback must be a normal dependency-pin revert,
  never an unreviewed force push.

### Exit Criteria

- PR URLs, merge status, and final revisions are recorded.
- LLMServerPlus has a concise dependency rationale in project documentation.
- A documented rollback returns both MLX-Swift and vMLX to the known-good
  fallback pair.

### Notes

- MLX-Swift PR: https://github.com/ml-explore/mlx-swift/pull/450 — merged
  upstream 2026-09-01 (see the 2026-09-12 entry below). It was not a blocker
  for the current official MLX-Swift release pin.
- vMLX PR: https://github.com/osaurus-ai/vmlx-swift-lm/pull/8 remains a
  pending external upstream follow-up. It is not a blocker for the published
  reconciled vMLX revision.
- 2026-09-12: the MLX-Swift PR above merged (`ab924c82`, 2026-09-01); the
  vMLX PR was re-pointed at official mlx-swift `ea8a17969` (head `abfc442`)
  the same day with the prior fork pin superseded. The consumer-side record:
  reconciliation branch `llmserverplus/2026-09-upstream-sync` `8616f2e`
  validated on LLMServerPlus branch `sync/2026-09-upstream` — full
  Xcode-staged suite (302/302) and live integration suite (10/10) pass,
  including `MetalStreamOwnershipTests`; vMLX's own plain-`swift test`
  run blocks on the known Metal resource staging issue in this
  environment and was not used as the gate. See the Audit Snapshot
  recheck for the full revision record.
- 2026-09-13: migration closed. The validated pair merged to LLMServerPlus
  `main` (`19702c4`) and passes the live gate there (302/302 + 10/10 live,
  `MetalStreamOwnershipTests` green). vMLX PR #8 was closed unmerged with a
  provenance comment — the upstream repo is inactive (frozen 2026-05-18)
  and tracking it has no value; its content is fully integrated and this
  document is the authoritative record. The known-good and rollback
  records above stand, with the current pair now `ea8a17969` + `8616f2e`.
- LLMServerPlus PR: not opened; the application worktree is pinned to the
  published vMLX branch `llmserverplus/2026-08-upstream-sync`.
- Current known-good pair: official `ml-explore/mlx-swift` declared from
  `0.31.4`, resolved by the lock file to `0.31.6` revision
  `0bb916c67f4b9e5c682cbe02a42c701c93ab5021`, and
  `vernonstinebaker/vmlx-swift-lm`
  `dda0d2c49e62b4492ead9379e7ba4760495d150b`.
- Rollback pair: `vernonstinebaker/mlx-swift`
  `c03e7c0859f7e390064bd8ee2f613453509a0a5d` and
  `vernonstinebaker/vmlx-swift-lm`
  `6477f0742b6deacdb52f0d71809b46d6b9666127`. Roll back by reverting both
  dependency declarations and resolving the package graph; do not force-push
  a dependency branch.
- 2026-08-09: `Scripts/xcode-mlx.sh test` now supplies the documented Phi-4
  model to `MetalStreamOwnershipTests` by default. The exact path may be
  overridden with `LLMSERVERPLUS_TEST_MODEL_PATH`, and `LLM_MODELS_DIR`
  changes the model root.
- 2026-08-09: `bash -n Scripts/xcode-mlx.sh` passes. `swiftformat --lint .`
  still reports 31 pre-existing formatting violations outside this migration.
- 2026-08-09: `Scripts/xcode-mlx.sh build --release` passes. An isolated
  release server on port 5802 used `/tmp/llmserverplus-release-benchmark` for
  configuration and was shut down with `POST /v1/shutdown` after benchmarking.
  The 32-token all-model regression sweep succeeded for 9 of 10 models; the
  only failure was the then-unsupported `gemma4_unified` 12B model. The
  directly comparable Phi-4-mini August baseline changed from 1,045 ms to
  1,100 ms mean TTFT and from 1,711 ms to 1,461 ms mean total latency.
- Release benchmark artifacts:
  `results/2026-08-09-upstream-release-regression-c1-c1.results.json`,
  `results/2026-08-09-upstream-release-session-c1-c1.results.json`,
  `results/2026-08-09-upstream-release-large-system-c1-c1.results.json`, and
  `results/2026-08-09-upstream-release-stateless-c1-c1.results.json`. The
  300-token session suite passed for all 9 supported models, and the GLM/Phi
  large-system and two-pass stateless suites passed. Cache diagnostics remained
  zero, a pre-existing instrumentation limitation, so the timing runs are not
  evidence of cache-counter accuracy.
- 2026-08-11: Release documentation records the current known-good pair,
  rollback pair, and Gemma 4 unified support. The remote benchmark matrix has
  not been rerun after MiniMax M3 provider configuration correction, so no
  complete remote benchmark claim is made. Credentials are never included in
  benchmark commands or artifacts.
- 2026-08-11: Release verification passed `swift package resolve`, `swift
  build`, `swiftlint --strict`, `Scripts/xcode-mlx.sh build --release`, and
  `Scripts/xcode-mlx.sh test`. Raw `swift test` remains unable to load the
  upstream Metal resource without Xcode staging; the Xcode-backed suite is the
  passing hardware regression gate. The remaining MLX-Swift and vMLX PRs are
  external follow-up only and do not block this completed documentation phase.

## Open Upstream Watch Items

### 2026-11-21: Inkling 2 Mini (`inkling2_loop`)

- Installed `mlx-community/Inkling-2-Mini-4bit` at
  `/Volumes/EnvoyUltra/models/mlx-community/Inkling-2-Mini-4bit/` (flat layout,
  17.3 GB, 4 shards, byte-size verified against the hub).
- **Not a serving or matrix target.** The pinned vMLX fork and upstream
  `ml-explore/mlx-swift-lm` main (through 2026-11-20) register no creator for
  `inkling2_loop`; an isolated Release-server probe returned
  `Unsupported model type: inkling2_loop`. The model card's only runnable path
  is the unmerged Python [mlx-lm#2086](https://github.com/ml-explore/mlx-lm/pull/2086).
- No local reimplementation: there is no upstream Swift source to port, and
  the repo's upstream-preference policy forbids compensating for a gap
  upstream has not shipped. Re-evaluate on each upstream lane advance; close
  this item only when upstream registers the architecture and a live load and
  benchmark pass. Tracked in fleet docs `llmserverplus-local-models.md`.
  Re-check 2026-11-21 against the `bab1d99` pin lane: no change — upstream
  `mlx-swift-lm` main and the lane have no `inkling` symbols, and Python
  `mlx-lm` PR #2086 is still open/unmerged.

## Recently Closed Architecture Gaps

### 2026-08-12: NVIDIA Nemotron-3.5-Lightning-30B-A3B

- `NemotronHConfiguration` now normalizes Lightning's `layers_block_type`
  values to its existing Mamba/attention/MoE pattern and drops the unused
  `mtp.*` multi-token-prediction head during load, matching `mlx_lm` behavior.
- Added config-decoding and MTP-sanitization coverage in the fork's
  `NemotronHTests`.
- Live validation loaded `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit`
  and returned `Hello!` and `The capital of France is Paris.` through the local
  OpenAI-compatible server.

### 2026-08-12: Meta Muse Glimmer 30B

- Ported the open upstream Muse Glimmer implementation from
  `ml-explore/mlx-swift-lm` PR #523 into the reconciled fork: native-resolution
  vision tower, sliding/full-attention text stack, MuseGlimmer processor,
  `muse_glimmer` VLM registration, and Onyx/ATEM tool protocol support.
- BatchEngine now routes framed protocols through their registered token stream
  decoder. This prevents Onyx control tokens from leaking into user content and
  also benefits GPT-OSS Harmony models.
- BatchEngine retains `LMOutput.State` per slot and uses stateful per-slot
  decode when required, preserving Qwen3.5 M-RoPE anchors across warm-session
  continuation.
- Live validation loaded `mlx-community/Muse-Glimmer-30B-4bit`; the local
  server produced the clean response `4` for a framed reasoning turn.

The published fork branch is
`vernonstinebaker/vmlx-swift-lm:llmserverplus/2026-08-upstream-sync` at
`dda0d2c49e62b4492ead9379e7ba4760495d150b`. MLX-Swift PR #450 and vMLX PR #8
remain external follow-up; the current pin uses the official MLX-Swift 0.31.6
release and does not depend on either pending PR.

### 2026-08-17: mlx-swift-lm main through 2026-08-14

- Merged `ml-explore/mlx-swift-lm` `d7dc03d` (2026-08-14) into
  `vernonstinebaker/vmlx-swift-lm` branch
  `llmserverplus/2026-08-17-upstream-sync`, keeping BatchEngine, DFlash/DDTree,
  Muse Glimmer, Nemotron Lightning, protocol-aware batch decode, and
  continuation-state reuse.
- Landed upstream `qwen3_5`-family MTP speculative decoding, Qwen JSON tool-call
  fallback, protocol-aware thinking budgets, tied-embedding sanitization,
  spec-dec LogitProcessor copy, rejected tool-call events, and video
  `UserInput`.
- BatchEngine now forwards `.rejectedToolCall` and handles throwing
  `LanguageModel.newCache()`.
- LLMServerPlus pins `1a0d059e1693d3062180e060d239941520275c35` (packed-stateful BatchEngine decode). Rollback is `9e80b75d51707b4db0b532d5116bab88306dfa7c`. Application
  APIs expose `draft_strategy=mtp` / profile `.mtp` / auto-prefer MTP,
  `thinking_budget`, and `video_url` content parts.
- MLX-Swift remains official `0.31.6`. PR #450 and vMLX PR #8 are still
  external follow-up and do not block this pin.
- Do not switch the application to vanilla `ml-explore/mlx-swift-lm` or to
  stale `osaurus-ai/vmlx-swift-lm` `main` (last moved 2026-05-15). The unique
  BatchEngine/DFlash/Lightning delta lives only on the vernon fork.

## Handoff Checklist

Before ending a session, update the active phase with:

- Phase status and date.
- Current repository and branch names.
- Exact base and head SHAs for every external worktree.
- Tests run, pass/fail/skip status, and the exact failing command for any
  blocker.
- Any external PR URL and its dependency order.
- Every changed file in LLMServerPlus and whether it is committed.
- Whether a live test server was started and the command used to shut it down.

Before resuming a session, run:

```bash
git status --short
git diff --check
git log --oneline -10
```

Then read the active phase and its most recent notes before changing files.
