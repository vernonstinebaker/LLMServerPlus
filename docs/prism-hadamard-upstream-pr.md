# Prism Hadamard upstream PR materials

This document is the submission package for the upstream contribution.
The work it covers lives in our `Sources/Inference/PrismHadamard*` and
companion tests; nothing in this package is applied at runtime outside
of `LLMServerPlus` consuming the pack `prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`.

Per AGENTS.md, the user reads and submits; we commit below.

## Why upstream?

The pack publishes MLX safetensors whose language-model projections are
stored in a Hadamard-rotated basis. Stock MLX loaders (mlx-lm, mlx-swift-lm,
mlx-vlm) skip the activation transform and the inverse-embedding
lookup, so they return wrong output rather than an error. The pack
ships its own 60-line load module (`runtime/runtime.py` + `runtime/artifact.py`)
that wraps stock ops; the README explicitly invites upstreaming the
Hadamard changes ("`Q2_0` ... It exists for testing and for the work to
upstream the Hadamard changes"). As of 2026-09-18 there is no
upstream PR or issue referencing this in `ml-explore/mlx-swift-lm`,
`ml-explore/mlx-swift`, or `ml-explore/mlx`.

## Proposed split

Three small PRs, ordered by dependency and acceptance:

### PR 1 — `ml-explore/mlx-swift-lm`: generic folded-rotation support

Branch name: `prism/folded-rotation-mlxlmcommon`

Scope: introduce a vendor-agnostic "folded-rotation" capability in
`MLXLMCommon`. Surface:

- `struct HadamardRotation` (forward/inverse) that wraps the existing
  `hadamardTransform` + sign-vector multiply in a value-type.
- `RotatedQuantizedLinear` and `RotatedEmbedding` subclasses of
  `QuantizedLinear` / `QuantizedEmbedding` (already `open`) that apply
  the activation transform pre-matmul / inverse transform post-gather.
  The factory's quantize pass already early-returns for modules that
  conform to `Quantized` (see `quantizeSingle`); we only need to ensure
  the rotated modules conform.
- A small manifest reader (`FoldedRotationManifest`) that parses a
  rotated-checkpoint manifest (e.g. the pack's `modules` array) and
  validates the fail-safe contract (block-size whitelist, sign vector
  ±1, dtype whitelist).

Files touched (estimated ~250 lines):

- `Libraries/MLXLMCommon/HadamardRotation.swift` (new)
- `Libraries/MLXLMCommon/RotatedModules.swift` (new)
- `Libraries/MLXLMCommon/FoldedRotationManifest.swift` (new)
- `Tests/MLXLMCommonTests/HadamardRotationTests.swift` (new)
- `Tests/MLXLMCommonTests/RotatedModulesTests.swift` (new)
- `Tests/MLXLMCommonTests/FoldedRotationManifestTests.swift` (new)

Tests: property + Sylvester-matrix ground truth; dense-dequantized
reference comparison on synthetic tensors; fail-safe rejection unit
tests. No new third-party deps; uses `hadamardTransform`, `quantizedMM`,
`dequantized` already exported from `MLX`.

Framing in the PR body: "Adds a generic folded-rotation facility for
checkpoint formats where weights are stored in a rotated basis. The
facility is config-driven and vendor-agnostic; the Prism Bonsai pack is
the first user, but nothing about the API is Prism-specific."

### PR 2 — `ml-explore/mlx-swift-lm`: `prism_hadamard_qwen35` model + factory

Branch name: `prism/qwen3-5-hadamard-text`

Scope: a `PrismHadamardQwen35TextModel: Module, LLMModel` that composes
(not subclasses) `Qwen35TextModel` because the upstream class is `public`,
not `open`, and lives in a different module — composition keeps the PR
fork-free. The wrapper exposes a `@ModuleInfo(key: "inner")` child that
holds the wrapped `Qwen35TextModel`; `sanitize` strips the
`language_model.` checkpoint namespace onto the wrapper tree, calls the
`RotatedQuantizedLinear` / `RotatedEmbedding` installer for the manifest's
modules, and applies the `inner.` prefix. `prepare()` is a no-op so the
fused GDN input projection never replaces the rotated projections with
shared views.

The factory entry is registered through the documented public
`LLMModelFactory.shared.typeRegistry.registerModelType(_:creator:)`. A
separate registration adds it to `VLMModelFactory.shared.typeRegistry`
when VLM serving is desired.

`isVisionModel(at:)` (in `GenerationHelpers.swift`) short-circuits to
`false` for this `model_type` when VLM support is not configured.

Files touched:

- `Libraries/MLXLLM/Models/PrismHadamardTextModel.swift` (new)
- `Libraries/MLXLLM/Models/PrismHadamardTextModelRegistration.swift` (new)
- One test file (live-gated)

Live tests (env-gated): documented in our fork's `PLAN.md` Phase 54 —
fwht bit-exact vs Python reference; hand-rolled text-forward parity;
factory-path 64/64 token agreement on three fixed prompts.

### PR 3 (optional) — `ml-explore/mlx-lm`: Python companion

Branch name: `prism/qwen35-folded-loader`

Scope: mirror `runtime/runtime.py` into upstream mlx-lm as an opt-in
pack loader (`PrismHadamardLoader`) with the same fail-safe validation.
This is what the pack authors invited ("the work to upstream the
Hadamard changes"). Out of scope of this package but the upstreamable
shape is identical to PR 1, just in Python.

### Risks and scope notes

- **`MLXLMCommon.QuantizedLinear` extension**: the rotated linear must
  *not* be re-quantized by the factory's default pass. `quantizeSingle`
  already early-returns for `Quantized` conformers; we ensure the
  rotated class conforms.
- **GDN fused-input projection**: Qwen3.5's Swift implementation fuses
  the in-projection of GDN layers for speed. The fusion replaces the
  rotated projections with shared views and silently drops the activation
  transform. The wrapper's `prepare()` is therefore a no-op; the loss
  of the fusion is a documented perf-only regression measured at
  unchanged decoded output and modest decode-cost increase (the matrix
  is bandwidth-bound; the WHT has only an O(d log d) overhead per
  forward). A second-pass PR to upstream a fused-rotated-projection kernel
  is possible but out of scope.
- **`QuantizedLinear` subclassing from another module**: PR 1 lives in
  MLXLMCommon and adds the rotated classes inside that target, so the
  subclassing constraint is satisfied.
- **Naming**: we frame the support as "folded rotation" (vendor-neutral)
  rather than naming the Prism pack in the API surface.

### Reviewer checklist

- `swift build`, `swift test`, `swiftformat --lint .`, `swiftlint --strict`
  pass on the new files.
- The rotated classes conform to `Quantized` (so the factory's quantize
  pass leaves them untouched) and to the same call-as-function shape as
  `QuantizedLinear` / `QuantizedEmbedding`.
- `HadamardRotation.apply(x: signs: inverse:)` uses non-mutating
  multiply (`v = signs * v`, not `v *= signs`) — the compound-assign
  form corrupts the pending lazy `hadamardTransform` graph.
- `validateSigns` refuses vectors whose values are outside ±1.

## How to submit

For each PR:
1. Create a branch off `ml-explore/main` (or the current default
   branch).
2. Port the corresponding files from `Sources/Inference/PrismHadamard*`
   into the target library's directory, adjusting target names and
   imports as needed.
3. Run the project's full verification gate (`swift build`,
   `swift test`, lint, format).
4. Submit with the corresponding title and description below.

### PR 1 title and description

Title: `Add folded-rotation support for rotated quantized checkpoints`

Description:

`Stock MLX loaders decode weights directly and assume a canonical
weight basis. Some checkpoints (the Prism Bonsai pack is the first)
store their weights in a rotated basis (blockwise orthogonal Hadamard
transform folded into the stored weights) and require a matching
activation transform at inference time to produce correct output.

This PR adds a vendor-neutral folded-rotation facility:
`HadamardRotation` (forward/inverse) using the existing
`hadamardTransform` + sign vector; `RotatedQuantizedLinear` and
`RotatedEmbedding` that conform to `Quantized` so the factory's
quantize pass leaves them untouched and apply the activation
transform before matmul / the inverse transform after a dequantized
gather; and a `FoldedRotationManifest` parser with the fail-safe
validation rules.

Tests cover property (orthogonality, sign-order, roundtrip), Sylvester-
matrix ground truth, dense-dequantized reference comparison, and
fail-safe rejection. No third-party deps. The facility is
vendor-agnostic; it does not name any specific pack.

### PR 2 title and description

Title: `Register prism_hadamard_qwen35 model type`

Description:

`Adds a composition-based wrapper model for the Prism Bonsai pack's
`prism_hadamard_qwen35` model type. The wrapper composes
`Qwen35TextModel` under an `inner` module key so we do not have to
subclass the upstream `public` (non-`open`) class. sanitize strips
the `language_model.` checkpoint namespace onto the wrapper tree,
calls the rotated-module installer for the manifest's modules, and
applies the `inner.` prefix. prepare() is a no-op so the fused GDN
input projection never replaces the rotated projections with shared
views.

Live-gated tests cover fwht bit-exact parity vs the pack's bundled
Python reference, hand-rolled text-forward parity, and full
factory-path greedy stream parity (64/64 token agreement on three
fixed prompts).

Depends on PR 1 for `HadamardRotation`, `RotatedQuantizedLinear`,
`RotatedEmbedding`, and `FoldedRotationManifest`.