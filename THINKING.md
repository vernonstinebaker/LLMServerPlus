# Thinking / Reasoning Streaming — Implementation Record

> This document is the execution record for reasoning/thinking-aware streaming in `llmserverplus`.
> All 14 phases from the original plan are complete. See `GAPS.md` for the post-implementation gap analysis and the remediation work that followed.

---

## Status: Complete

All phases shipped. `swift build` and `swift test` pass.

---

## Shipped Contract

### Request opt-in

Send `"include_reasoning": true` in a `/v1/chat/completions` request to enable the reasoning-aware streaming path.

Omitting the field (or setting it to `false`) uses the default OpenAI-compatible streaming path, which never surfaces reasoning.

### Default path (backward compatible)

- Uses `streamChat(...)` on all services and providers.
- Emits only `delta.content`, `delta.tool_calls`, and `finish_reason`.
- `delta.reasoning_content` is never present.
- Compatible with existing clients that only read `delta.content`.
- Provider-native reasoning (OpenAI `reasoning_content`, Gemini `thought: true` parts, Anthropic `thinking_delta`) is actively suppressed before forwarding.

### Opt-in reasoning-aware path

- Enabled by `include_reasoning: true` in the request.
- Uses `streamNormalizedEvents(...)` on all services and providers.
- Emits reasoning chunks with `delta.reasoning_content` set and `delta.content` null.
- Emits answer chunks with `delta.content` set and `delta.reasoning_content` null.
- `include_reasoning` is propagated through provider routing and upstream request encoding.
- Supported for local MLX inference and all three remote providers (OpenAI-compatible, Anthropic, Gemini).

### Provider behavior summary

| Provider | Default path | Opt-in path |
|----------|-------------|-------------|
| Local MLX | `streamWithTools` — tags stripped, no reasoning | `streamEventsWithTools` → `streamNormalizedEvents` — reasoning events emitted |
| OpenAI-compatible | `streamChat` — `reasoning_content` stripped from forwarded chunks | `streamNormalizedEvents` — `reasoning_content` decoded and emitted |
| Anthropic | `streamChat` — `thinking_delta` suppressed | `streamNormalizedEvents` — `thinking_delta` emitted as reasoning |
| Gemini | `streamChat` — `thought: true` parts filtered | `streamNormalizedEvents` — `thought: true` parts emitted as reasoning |

---

## Original Design Decisions (Shipped As Specified)

1. Supported inline reasoning tags are allowlisted: `think`, `thinking`.
2. Unknown tags remain ordinary answer content.
3. Reasoning events strip raw tags — clients receive clean text.
4. Non-streaming responses exclude reasoning from final assistant text.
5. Tool-call detection wins over reasoning segmentation for valid tool blocks.
6. Provider-native structured reasoning is preferred over reparsing flattened text.
7. Default public OpenAI-compatible streaming is backward compatible.
8. `include_reasoning` is the explicit opt-in — not a default payload change.

---

## Implementation Phases (All Complete)

### Phase 0 — Re-baseline Tests ✓
Locked current local and provider streaming behavior with tests before any reasoning work.

### Phase 1 — ReasoningDetection ✓
Implemented `Sources/Inference/ReasoningDetection.swift` — incremental allowlisted tag parser handling split tags, malformed input, and partial EOF conditions.

### Phase 2 — ModelRuntimeEvent.reasoning ✓
Added `case reasoning(String)` to `ModelRuntimeEvent` in `Sources/Inference/GenerationTypes.swift`.

### Phase 3 — StreamAccumulator integration ✓
Integrated `ReasoningDetection` into `StreamAccumulator`. Reasoning tags inside valid tool blocks do not escape. Malformed markup preserved as ordinary content.

### Phase 4 — streamEventsWithTools ✓
Added `streamEventsWithTools(...)` on `ModelRuntimeServing` and `ModelRuntime`. `streamWithTools(...)` remains as a compatibility flattening adapter.

### Phase 5 — Non-streaming exclusion ✓
`ModelRuntime.respondWithTools` ignores `.reasoning(...)` events. Non-streaming completions exclude reasoning text.

### Phase 6 — NormalizedStreamEvent ✓
Added `Sources/LLMServerModels/NormalizedStreamEvent.swift` with cases `content`, `reasoning`, `toolInvocation`, `finish`. Local mappers project `ModelRuntimeEvent` into this model.

### Phase 7 — Provider investigation ✓
Added provider fixtures and tests documenting real reasoning-bearing payload shapes for OpenAI-compatible (`reasoning_content`), Anthropic (`thinking_delta`), and Gemini (`thought: true`).

### Phase 8 — Provider normalization ✓
Implemented `streamNormalizedEvents(...)` on `OpenAIProvider`, `AnthropicProvider`, and `GeminiProvider`. Each provider maps its native reasoning format into `NormalizedStreamEvent.reasoning`.

### Phase 9 — Compatibility strategy ✓
Default `/chat/completions` path remains fully backward compatible. No reasoning leaks on the default path. All three providers suppress provider-native reasoning on their default `streamChat(...)` path.

### Phase 10 — App migration plan ✓
Documented migration sequence. Backend ships first; `llmservercontrol` migrates after.

### Phase 11 — Opt-in app-facing path ✓
`include_reasoning: true` selects `streamNormalizedEvents` in `OpenAIHandler`. `OpenAIHandler.normalizedEventToChunk` converts events to standard `ChatCompletionChunk` with `reasoning_content` or `content` set.

### Phase 12 — Documentation ✓
`API.md` updated with `include_reasoning` field, `reasoning_content` delta field, and provider behavior notes.

### Phase 13 — Resilience ✓
`ReasoningDetection` handles long plain text, long reasoning sections, alternating blocks, reasoning inside tool JSON, and reasoning inside masked XML tool blocks.

---

## Post-Implementation Gap Remediation (Complete)

After the 14 phases shipped, a gap analysis in `GAPS.md` identified four remaining issues. All have been resolved:

**Gap 1 — `include_reasoning` dropped on provider routing**: Fixed in `ModelServiceRouter.upstreamRequest` and `OpenAIProvider.completeChat`/`streamChat`. Tests added.

**Gap 2 — Default provider streaming leaked reasoning**: Fixed by sanitizing `reasoning_content` from forwarded chunks in `OpenAIProvider.streamChat` and filtering `thought: true` parts in `GeminiProvider.streamChat`. Tests added.

**Gap 4 — Stale test names**: Renamed stale tests in `OpenAIProviderTests`, `GeminiProviderTests`, `AnthropicProviderTests` to reflect current shipped behavior.

**Gap 5 — End-to-end contract audit**: Added `streamNormalizedEvents` routing tests in `ModelServiceRouterTests` and end-to-end mock tracking in `OpenAIHandlerTests`.

---

## Remaining Work

None. See `GAPS.md` perfect completion checklist — all items are satisfied.
