# Thinking / Reasoning Streaming — Implementation Record

> This document is the implementation record for reasoning/thinking-aware streaming in `llmserverplus`.
> All planned work and all post-implementation gaps are resolved. See the completion checklist at the bottom.

---

## Status: Complete

All 14 phases are implemented. All gaps identified in post-implementation review are resolved.

Validated state:

- `swift build` passes
- `swift test` passes with zero failures
- `swift test --filter OpenAIProviderTests` passes (11/11)
- `swift test --filter AnthropicProviderTests` passes
- `swift test --filter GeminiProviderTests` passes

---

## Shipped Contract

### Request opt-in

Send `"include_reasoning": true` in a `/v1/chat/completions` request to enable the reasoning-aware streaming path.

Omitting the field, or setting it to `false`, uses the default OpenAI-compatible streaming path.

### Default path (backward compatible)

- Uses `streamChat(...)` on local and provider-backed services.
- Emits only `delta.content`, `delta.tool_calls`, and `finish_reason`.
- `delta.reasoning_content` is never present on the default compatibility path.
- Compatible with existing clients that only read `delta.content`.

### Opt-in reasoning-aware path

- Enabled by `include_reasoning: true` in the request.
- Uses `streamNormalizedEvents(...)` through the OpenAI handler reasoning-aware branch.
- Emits reasoning chunks with `delta.reasoning_content` set and `delta.content` nil.
- Emits answer chunks with `delta.content` set and `delta.reasoning_content` nil.

### Provider behavior

| Provider | Default path | Reasoning-aware path |
|----------|-------------|----------------------|
| Local MLX | `streamWithTools` compatibility flattening, no surfaced reasoning | `streamEventsWithTools` → `streamNormalizedEvents` emits reasoning events |
| OpenAI-compatible | `streamChat` strips `reasoning_content` from forwarded chunks | `streamNormalizedEvents` decodes raw upstream chunks and maps `reasoning_content` → `.reasoning(...)` |
| Anthropic | `streamChat` suppresses `thinking_delta` | `streamNormalizedEvents` emits `thinking_delta` as reasoning |
| Gemini | `streamChat` filters `thought: true` parts | `streamNormalizedEvents` emits `thought: true` parts as reasoning |

---

## Shipped Design Decisions

1. Supported inline reasoning tags are allowlisted: `think`, `thinking`.
2. Unknown tags remain ordinary answer content.
3. Reasoning events strip raw tags before downstream emission.
4. Non-streaming responses exclude reasoning from final assistant text.
5. Tool-call detection wins over reasoning segmentation for valid tool blocks.
6. Provider-native structured reasoning is preferred over reparsing flattened text.
7. Default public OpenAI-compatible streaming remains compatibility-first.
8. `include_reasoning` is the explicit opt-in for surfaced reasoning.
9. `OpenAIProvider` uses a shared private `rawChunkStream(...)` helper. `streamChat` sanitizes from it; `streamNormalizedEvents` reads it directly without sanitization.

---

## Implemented Work

### Phase 0 — Re-baseline Tests ✓

Current local and provider streaming behavior was locked down with tests before reasoning changes were integrated.

### Phase 1 — ReasoningDetection ✓

Implemented `Sources/Inference/ReasoningDetection.swift` as an incremental allowlisted tag parser handling split tags, malformed input, and partial EOF conditions.

### Phase 2 — `ModelRuntimeEvent.reasoning` ✓

Added `case reasoning(String)` to `ModelRuntimeEvent` in `Sources/Inference/GenerationTypes.swift`.

### Phase 3 — `StreamAccumulator` integration ✓

Integrated `ReasoningDetection` into `StreamAccumulator`. Reasoning tags inside valid tool blocks do not escape. Malformed markup is preserved as ordinary content.

### Phase 4 — `streamEventsWithTools(...)` ✓

Added `streamEventsWithTools(...)` on `ModelRuntimeServing` and `ModelRuntime`. `streamWithTools(...)` remains as a compatibility flattening adapter.

### Phase 5 — Non-streaming exclusion ✓

`ModelRuntime.respondWithTools` ignores `.reasoning(...)` events. Non-streaming completions exclude reasoning text.

### Phase 6 — `NormalizedStreamEvent` ✓

Added `Sources/LLMServerModels/NormalizedStreamEvent.swift` with:

- `content`
- `reasoning`
- `toolInvocation`
- `finish`

Local mappers project `ModelRuntimeEvent` into this model.

### Phase 7 — Provider investigation ✓

Added provider fixtures and tests documenting reasoning-bearing payload shapes for:

- OpenAI-compatible `reasoning_content`
- Anthropic `thinking_delta`
- Gemini `thought: true`

### Phase 8 — Provider normalization ✓

Implemented `streamNormalizedEvents(...)` on:

- `OpenAIProvider` — decodes raw upstream chunks via `rawChunkStream`; maps `reasoning_content` → `.reasoning(...)`
- `AnthropicProvider` — maps `thinking_delta` → `.reasoning(...)`
- `GeminiProvider` — maps `thought: true` parts → `.reasoning(...)`

### Phase 9 — Compatibility strategy ✓

Default `/chat/completions` behavior is compatibility-first across all providers:

- OpenAI-compatible provider: `streamChat` sanitizes chunks to strip `reasoningContent`
- Gemini: `streamChat` filters `thought: true` parts
- Anthropic: `streamChat` suppresses `thinking_delta`

Proven by tests that the default and opt-in paths diverge intentionally on identical upstream payloads.

### Phase 10 — App migration planning ✓

Backend-first migration sequencing documented. `llmservercontrol` migrates after the backend contract is complete.

### Phase 11 — Opt-in app-facing path ✓

`include_reasoning: true` selects the reasoning-aware handler path in `OpenAIHandler`. `OpenAIHandler.normalizedEventToChunk(...)` converts normalized events to `ChatCompletionChunk` using `reasoning_content` or `content` as appropriate. Fully closed for local, Anthropic, Gemini, and OpenAI-compatible provider paths.

### Phase 12 — Documentation ✓

`API.md` documents:

- `include_reasoning`
- `reasoning_content`
- default-path compatibility behavior

### Phase 13 — Resilience ✓

`ReasoningDetection` handles:

- long plain text
- long reasoning sections
- alternating blocks
- reasoning-like content inside tool JSON
- reasoning-like content inside masked XML tool blocks

---

## Post-Implementation Gap Remediation ✓

All gaps identified in `GAPS.md` during post-implementation review have been resolved.

### Gap 1 — `OpenAIProvider.streamNormalizedEvents` dropped reasoning (FIXED)

Root cause: `streamNormalizedEvents` was calling `streamChat`, which sanitizes away `reasoningContent` before normalization reads it.

Fix: extracted a private `rawChunkStream(...)` helper that decodes raw upstream SSE chunks without sanitization. `streamChat` sanitizes from it. `streamNormalizedEvents` reads it directly.

Evidence: `swift test --filter OpenAIProviderTests` — 11/11 pass including `streamNormalizedEvents emits reasoning event for reasoning_content delta` and `streamNormalizedEvents preserves reasoning_content that streamChat strips`.

### Gap 2 — `include_reasoning` dropped on provider-routed requests (FIXED)

`ModelServiceRouter.ProviderAdapter.upstreamRequest` now propagates `includeReasoning`. `OpenAIProvider.completeChat` and `streamChat` encode `include_reasoning` in the upstream request body.

### Gap 3 — Default provider streaming leaked reasoning (FIXED)

`OpenAIProvider.streamChat` sanitizes chunks. `GeminiProvider.streamChat` filters thought parts. `AnthropicProvider.streamChat` suppresses thinking deltas.

### Gap 4 — Stale test names and comments (FIXED)

Tests renamed across `OpenAIProviderTests`, `GeminiProviderTests`, `AnthropicProviderTests`. MARK comments removed.

### Gap 5 — End-to-end contract audit (FIXED)

`streamNormalizedEvents` routing tests added to `ModelServiceRouterTests`. Tracking added to `OpenAIHandlerTests` mock.

---

## Completion Checklist

- [x] `swift build` passes
- [x] `swift test` passes with zero failures
- [x] `swift test --filter OpenAIProviderTests` passes (11/11)
- [x] `GAPS.md` contains no remaining functional gaps
- [x] Default path suppresses reasoning on all provider paths
- [x] Opt-in path preserves reasoning on all provider paths
- [x] Local, OpenAI-compatible, Anthropic, and Gemini flows follow the same public contract
- [x] `API.md` documents the shipped behavior
- [x] `THINKING.md` accurately reflects implementation status
