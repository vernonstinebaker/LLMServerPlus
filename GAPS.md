# Remaining Gaps For Thinking / Reasoning Streaming

This document captures the remaining gaps after validating the current implementation against `THINKING.md` and running the backend build and test suite.

Validation performed:

- `swift build` in `llmserverplus`: passed
- `swift test` in `llmserverplus`: passed

The local/runtime reasoning pipeline is largely implemented and well-covered by tests. The remaining issues are concentrated in provider-path contract consistency, request propagation, and a small amount of stale documentation/test wording.

---

## Executive Summary

The implementation is close, but not yet a perfect completion of the intended design.

The two most important remaining issues are:

1. `include_reasoning` is not propagated cleanly through provider-routed OpenAI-compatible requests.
2. The default streaming compatibility path can still surface reasoning on some provider paths, which conflicts with the documented contract that reasoning is only surfaced when `include_reasoning` is enabled.

There are also documentation and test-name cleanups needed so the codebase accurately reflects the shipped behavior.

---

## Gap 1: `include_reasoning` Is Dropped On Provider-Routed Requests

### What is happening

The backend now supports:

- request field: `include_reasoning`
- response delta field: `reasoning_content`
- reasoning-aware streaming via `streamNormalizedEvents(...)`

However, provider-routed requests currently rebuild the upstream request and drop `include_reasoning`.

Relevant code:

- `Sources/LLMServerModels/OpenAIModels.swift`
- `Sources/ServerCore/ModelServiceRouter.swift`
- `Sources/Providers/OpenAIProvider.swift`

Specific issue points:

- `OpenAIModels.ChatCompletionRequest` includes `includeReasoning`
- `ModelServiceRouter.ProviderAdapter.upstreamRequest(from:)` reconstructs the request without `includeReasoning`
- `OpenAIProvider.streamChat(request:)` reconstructs a new request payload without `includeReasoning`

### Why this matters

This creates a silent contract failure for provider-prefixed models.

Example impact:

- a client sends `include_reasoning: true`
- the request is routed to an OpenAI-compatible upstream provider
- the upstream request may not receive the opt-in flag
- the normalized backend path cannot rely on upstream reasoning even when the client explicitly requested it

This makes provider-backed reasoning support inconsistent with local inference and inconsistent with the documented API surface.

### Why this is a correctness issue, not just cleanup

The reasoning-aware path is already shipped as part of the backend contract. If the opt-in signal is dropped, callers get behavior that depends on routing internals rather than the documented request.

That is a functional gap.

### Required remediation

1. Update `ModelServiceRouter.ProviderAdapter.upstreamRequest(from:)` to preserve `includeReasoning`.
2. Update `OpenAIProvider.streamChat(request:)` request reconstruction to preserve `includeReasoning`.
3. Audit any other request-rebuild sites to ensure `includeReasoning` is not lost.
4. Add or update tests proving that provider-routed requests preserve `include_reasoning` all the way to the upstream payload.

### Tests needed to close this gap

Add or update tests for:

- provider adapter request propagation
- OpenAI provider encoded upstream request body
- provider-routed streaming with `include_reasoning: true`

Recommended assertions:

- encoded upstream JSON contains `"include_reasoning":true`
- provider-prefixed requests preserve reasoning opt-in semantics end-to-end

### Completion criteria

This gap is closed only when `include_reasoning` survives provider routing and outbound provider request encoding everywhere it is intended to.

---

## Gap 2: Default Provider Streaming Path Can Still Leak Reasoning

### What is happening

The documented contract in `API.md` says:

- default streaming remains OpenAI-compatible
- reasoning is surfaced separately only when `include_reasoning` is enabled

That is not consistently true today across provider paths.

Relevant code:

- `Sources/Providers/OpenAIProvider.swift`
- `Sources/Providers/GeminiProvider.swift`
- `Sources/Providers/AnthropicProvider.swift`
- `Sources/ServerCore/OpenAIHandler.swift`
- `API.md`

Observed behavior:

### OpenAI-compatible upstream providers

`OpenAIProvider.streamChat(...)` forwards upstream chunks as-is.

If an upstream OpenAI-compatible provider sends `delta.reasoning_content` on its default stream, the backend default path can leak that field through unchanged.

### Gemini provider

`GeminiProvider.streamChat(...)` currently emits `thought: true` parts as ordinary `delta.content` text in the default path.

That means reasoning may appear in the default compatibility stream even when `include_reasoning` is not enabled.

### Anthropic provider

Anthropic default stream currently ignores thinking deltas in `streamChat(...)`, which is closer to the documented contract.

So provider behavior is currently inconsistent.

### Why this matters

This is the most important remaining contract mismatch.

Current clients, including `llmservercontrol`, depend on the default compatibility path staying stable. If some providers leak reasoning while others suppress it, behavior differs by backend routing instead of by request mode.

That breaks the intended design:

- default path: compatibility-first
- opt-in path: reasoning-aware

### Why this is more than an edge case

The backend has already introduced:

- `include_reasoning`
- `reasoning_content`
- `streamNormalizedEvents(...)`

That means there is now an explicit public distinction between:

- compatibility streaming
- reasoning-aware streaming

Any reasoning leak on the default path undermines that distinction.

### Required remediation

1. Define one strict rule for default provider streaming:
   - default path must not surface reasoning separately
   - default path must not merge provider-native reasoning into visible answer text unless that is intentionally part of compatibility policy
2. Apply that rule consistently across all providers.

Recommended implementation direction:

- `streamChat(...)` on the default path should suppress provider-native reasoning fields/blocks
- `streamNormalizedEvents(...)` should surface reasoning semantically
- `OpenAIHandler` should continue using `include_reasoning` to select the reasoning-aware path

### Provider-specific remediation steps

#### OpenAIProvider

Decide how to handle upstream `reasoning_content` on the default path.

Recommended fix:

- sanitize forwarded chunks so default `streamChat(...)` emits standard content-only compatibility chunks
- reserve `reasoning_content` for the `include_reasoning` path

#### GeminiProvider

Recommended fix:

- suppress `thought: true` parts in default `streamChat(...)`
- emit them only through `streamNormalizedEvents(...)`

#### AnthropicProvider

Keep the current default suppression behavior unless there is a documented compatibility need to do otherwise.

### Tests needed to close this gap

Add or update tests proving:

- default provider streaming emits only compatibility-safe `delta.content` and standard finish/tool behavior
- default provider streaming does not emit `reasoning_content`
- default provider streaming does not leak Gemini `thought: true` content into `delta.content`
- opt-in reasoning-aware path still emits reasoning correctly

### Completion criteria

This gap is closed only when default streaming behavior is uniform across local and provider-backed models:

- no reasoning surfaced on default path
- reasoning surfaced only on the explicit reasoning-aware path

---

## Gap 3: `THINKING.md` Is No Longer A Current Execution Record

### What is happening

`THINKING.md` still reads primarily as a future implementation plan, but most of the major phases are already implemented in code.

Already implemented in the codebase:

- `ReasoningDetection`
- `ModelRuntimeEvent.reasoning`
- `streamEventsWithTools(...)`
- `NormalizedStreamEvent`
- local normalization in `MLXService`
- provider normalization methods
- opt-in reasoning-aware path via `include_reasoning`
- `reasoning_content` in `OpenAIModels.Delta`

### Why this matters

This is a documentation gap, not a runtime correctness bug, but it matters because:

- future agents may duplicate already-completed work
- reviewers cannot tell what remains unfinished
- the document implies unresolved design choices that the code has already resolved

### Required remediation

Update `THINKING.md` so it reflects current reality:

1. mark completed phases as completed
2. convert remaining items into a short, explicit finish list
3. replace “possible contract choices” with the actual shipped backend contract
4. link directly to `GAPS.md` for the remaining delta to reach full completion

### Completion criteria

`THINKING.md` should become an accurate status and execution record, not a hypothetical future-state plan.

---

## Gap 4: Stale Test Names And Commentary Reduce Clarity

### What is happening

Some tests still describe older behavior even though the implementation has moved on.

Examples observed during review:

- tests implying `OpenAIModels.Delta` ignores `reasoning_content`, even though `reasoningContent` now exists
- tests implying `GeminiModels.Part` does not decode `thought`, even though `thought` now exists
- tests/comments describing current model gaps that have already been implemented

### Why this matters

This does not currently break functionality, but it creates confusion during future maintenance and code review.

In a feature area with subtle compatibility semantics, misleading test names are a real maintenance hazard.

### Required remediation

1. Rename stale tests to match current behavior.
2. Remove or rewrite stale “documents current gap” commentary where the gap is no longer real.
3. Keep tests focused on the actual distinction that still exists:
   - default compatibility path
   - reasoning-aware opt-in path

### Completion criteria

Tests and comments should accurately describe the current shipped behavior and the actual remaining gaps.

---

## Gap 5: End-To-End Contract Closure Still Needs One Final Pass

### What is happening

The building blocks are present, but the feature still needs one last end-to-end contract audit after the two major provider-path gaps are fixed.

### Why this matters

This feature spans:

- local inference
- provider normalization
- OpenAI-compatible transport
- public request/response schema
- downstream app compatibility

That means a “perfect” implementation requires confirming all layers line up after remediation.

### Required remediation

After fixing Gaps 1 and 2, perform a final audit covering:

1. local default stream
2. local `include_reasoning` stream
3. OpenAI-compatible provider default stream
4. OpenAI-compatible provider `include_reasoning` stream
5. Anthropic provider default stream
6. Anthropic provider `include_reasoning` stream
7. Gemini provider default stream
8. Gemini provider `include_reasoning` stream
9. OpenAIHandler end-to-end encoding behavior
10. `API.md` examples and wording

### Tests needed to fully close this

Add explicit end-to-end tests asserting:

- default path produces compatibility-safe chunks only
- opt-in path produces `reasoning_content` chunks and `content` chunks separately
- a legacy content-only decoder can still consume default chunks
- provider-routed requests preserve `include_reasoning`

### Completion criteria

The feature is 100% complete only when the same contract is proven across all supported routing modes.

---

## Recommended Remediation Order

To reach a truly complete implementation, fix in this order:

1. Gap 1: preserve `include_reasoning` through provider routing and outbound provider request encoding.
2. Gap 2: make default provider streaming uniformly compatibility-safe.
3. Gap 5: run a final end-to-end contract closure pass and add missing integration assertions.
4. Gap 3: update `THINKING.md` to match the now-complete implementation state.
5. Gap 4: clean up stale test names and commentary.

---

## Perfect Completion Checklist

The implementation can be considered perfect and complete only when all of the following are true:

- `include_reasoning` survives all provider-routing and provider-encoding paths
- default streaming never leaks reasoning across any local or provider-backed path
- reasoning appears only on the explicit reasoning-aware path
- local, OpenAI-compatible, Anthropic, and Gemini flows all follow the same public contract
- `API.md` documents the exact shipped behavior
- `THINKING.md` accurately reflects implementation status
- tests accurately describe current behavior
- `swift build` passes
- `swift test` passes
