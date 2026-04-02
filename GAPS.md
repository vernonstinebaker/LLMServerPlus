# Remaining Gaps For Thinking / Reasoning Streaming

All gaps have been resolved. This document is retained for historical reference.

---

## Final Validation

- `swift build`: passed
- `swift test`: passed (zero failures)
- `swift test --filter OpenAIProviderTests`: passed (11/11)

---

## Resolved Gaps

### Gap 1 — `OpenAIProvider.streamNormalizedEvents` dropped reasoning (RESOLVED)

Root cause: `streamNormalizedEvents` called `streamChat`, which sanitized away `reasoningContent` before normalization could read it.

Fix: extracted a private `rawChunkStream(...)` helper. `streamChat` sanitizes from it. `streamNormalizedEvents` reads it directly without sanitization.

Tests:
- `streamNormalizedEvents emits reasoning event for reasoning_content delta` — passes
- `streamChat strips reasoning_content from forwarded chunks` — passes
- `streamNormalizedEvents preserves reasoning_content that streamChat strips` — passes (regression test added)

### Gap 2 — `include_reasoning` dropped on provider-routed requests (RESOLVED)

`ModelServiceRouter.ProviderAdapter.upstreamRequest` propagates `includeReasoning`. `OpenAIProvider.completeChat` and `streamChat` encode `include_reasoning` in the upstream request body.

### Gap 3 — Default provider streaming leaked reasoning (RESOLVED)

`OpenAIProvider.streamChat` sanitizes chunks. `GeminiProvider.streamChat` filters thought parts. `AnthropicProvider.streamChat` suppresses thinking deltas.

### Gap 4 — Stale test names and comments (RESOLVED)

Tests renamed across `OpenAIProviderTests`, `GeminiProviderTests`, `AnthropicProviderTests`. MARK comments removed.

### Gap 5 — End-to-end contract audit (RESOLVED)

`streamNormalizedEvents` routing tests added to `ModelServiceRouterTests`. Tracking added to `OpenAIHandlerTests` mock.

---

## Perfect Completion Checklist

- [x] OpenAI-compatible upstream reasoning survives through `streamNormalizedEvents(...)`
- [x] Default streaming still suppresses reasoning on the compatibility path
- [x] Reasoning appears only on the explicit reasoning-aware path
- [x] Local, OpenAI-compatible, Anthropic, and Gemini flows follow the same public contract
- [x] `API.md` documents the exact shipped behavior
- [x] `THINKING.md` accurately reflects implementation status
- [x] `swift build` passes
- [x] `swift test` passes
- [x] `swift test --filter OpenAIProviderTests` passes
