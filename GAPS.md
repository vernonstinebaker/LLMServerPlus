# Remaining Gaps For Thinking / Reasoning Streaming

All functional implementation gaps identified during review have been resolved.

This document is retained as a historical record of the final issues that had to be closed during the deep review pass.

---

## Final Validation

Validation completed during the final review:

- `swift build`: passed
- `swift test --filter OpenAIProviderTests`: passed
- `swift test --filter ModelServiceRouterTests`: passed
- `swift test --filter ReasoningDetectionTests`: passed
- `swift test --filter OpenAIHandlerTests`: passed
- full `swift test`: completed successfully when captured to `/tmp/llmserverplus-swift-test.log`, with no `failed` matches found in the captured log

Validation caveat:

- the full-suite log still ends with an MLX metallib runtime warning from the MLX dependency, even though no test failures were detected

---

## Resolved Gaps

### Gap 1 — `OpenAIProvider.streamNormalizedEvents(...)` dropped reasoning (RESOLVED)

Root cause:

- `streamNormalizedEvents(...)` previously called `streamChat(...)`
- `streamChat(...)` sanitized away `reasoningContent`
- normalization then ran on already-sanitized chunks

Fix:

- extracted a private `rawChunkStream(...)` helper
- `streamChat(...)` sanitizes from raw chunks
- `streamNormalizedEvents(...)` now reads raw upstream chunks directly

Evidence:

- `streamNormalizedEvents emits reasoning event for reasoning_content delta` passes
- `streamChat strips reasoning_content from forwarded chunks` passes
- `streamNormalizedEvents preserves reasoning_content that streamChat strips` passes

### Gap 2 — `include_reasoning` propagation on provider-routed requests (RESOLVED)

Fix:

- `ModelServiceRouter.ProviderAdapter.upstreamRequest(...)` propagates `includeReasoning`
- `OpenAIProvider.completeChat(...)` and `streamChat(...)` encode `include_reasoning` in outbound provider request bodies

Evidence:

- `upstreamRequest propagates includeReasoning to provider via completeChat` passes
- `upstreamRequest propagates includeReasoning to provider via streamChat` passes
- `streamChat encodes include_reasoning in upstream request body when set` passes
- `completeChat encodes include_reasoning in upstream request body when set` passes

### Gap 3 — Default provider streaming leaked reasoning (RESOLVED)

Fix:

- `OpenAIProvider.streamChat(...)` sanitizes away `reasoning_content`
- `GeminiProvider.streamChat(...)` filters `thought: true` parts
- `AnthropicProvider.streamChat(...)` suppresses `thinking_delta`

Evidence:

- `streamChat strips reasoning_content from forwarded chunks` passes
- `default streamChat suppresses thought:true parts from forwarded chunks` passes
- `default streamChat suppresses thinking_delta events` passes

### Gap 4 — `ModelService.streamNormalizedEvents(...)` protocol dispatch bug (RESOLVED)

Root cause:

- `streamNormalizedEvents(...)` existed only in the `ModelService` protocol extension
- it was not a protocol requirement
- calls through `any ModelService` could therefore bypass specialized implementations and fall back to the default extension behavior
- this broke provider-routed normalized streaming under existential dispatch

Impact:

- `ModelServiceRouterTests` exposed the problem
- provider `streamNormalizedEvents(...)` calls could silently route through the wrong implementation shape

Fix:

- promoted both normalized streaming methods to real `ModelService` protocol requirements:
  - `streamNormalizedEvents(request:)`
  - `streamNormalizedEvents(request:priority:)`
- updated affected test doubles accordingly

Evidence:

- `streamNormalizedEvents routes provider models and strips prefix` now passes
- `OpenAIHandler` targeted tests still pass with the normalized path in use

### Gap 5 — Documentation drift in `THINKING.md` (RESOLVED)

Fix:

- `THINKING.md` was updated to stop overstating completion while the provider bug was open
- after the final fixes, the document again matches the implemented state

### Gap 6 — End-to-end contract closure (RESOLVED)

The following now have direct coverage or targeted validation:

- local reasoning detection and segmentation
- local normalized event streaming
- provider reasoning normalization for OpenAI-compatible, Anthropic, and Gemini
- default-path reasoning suppression for all three provider types
- routing through `ModelServiceRouter`
- OpenAI handler opt-in reasoning chunk encoding

---

## Residual Non-Functional Caveat

There is one remaining non-functional caveat worth keeping on record:

### MLX metallib runtime warning during full test runs

Observed behavior:

- the captured full-suite log ends with an MLX metallib warning from the dependency
- no explicit test failure was detected in the captured log

Why this is not currently treated as a functional implementation gap:

- targeted reasoning/provider/router/handler suites all pass
- `swift build` passes
- the logged full-suite run did not contain failure markers

Why it is still worth noting:

- it makes the end of the full-suite output noisier than ideal
- future validation tooling may want a cleaner final success signal

This is not currently blocking the reasoning/thinking feature from being considered functionally complete.

---

## Perfect Completion Checklist

- [x] OpenAI-compatible upstream reasoning survives through `streamNormalizedEvents(...)`
- [x] Default streaming suppresses reasoning on the compatibility path
- [x] Reasoning appears only on the explicit reasoning-aware path
- [x] Local, OpenAI-compatible, Anthropic, and Gemini flows follow the same public contract
- [x] `API.md` documents the exact shipped behavior
- [x] `THINKING.md` accurately reflects implementation status
- [x] `swift build` passes
- [x] `swift test --filter OpenAIProviderTests` passes
- [x] `swift test --filter ModelServiceRouterTests` passes
- [x] `swift test --filter ReasoningDetectionTests` passes
- [x] `swift test --filter OpenAIHandlerTests` passes
