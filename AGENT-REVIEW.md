# AGENT-REVIEW

Scope: merged and cross-validated review of `REVIEW-AGENT1.md` and `REVIEW-AGENT2.md`. This file keeps only findings that were confirmed against the current source, plus a short list of Agent 2 claims that did not hold up as concrete findings.

## High

1. `Sources/Inference/MLXService.swift:254-264`
Type: incorrect implementation

`resolveModelPath(_:)` builds a filesystem path by splitting the user-supplied model ID on `/` and appending each component directly under `modelsDirectory`. There is no normalization or containment check after appending. Inputs containing `..` can escape the configured models root and still pass the later `config.json` existence check.

Why it matters: model selection is user-controlled API input. This allows serving arbitrary directories outside the configured models directory if they contain a `config.json`.

2. `Sources/Inference/MLXService.swift:254-264` and `Sources/Inference/ModelDiscovery.swift:59-76`
Type: incorrect implementation

`MLXService.resolveModelPath(_:)` accepts any directory containing `config.json`, while `ModelDiscovery.isValidModel(at:)` requires `config.json`, a tokenizer file, and at least one `.safetensors` file. The serving path and discovery path therefore disagree on what counts as a valid model.

Why it matters: the server can accept models that the UI/listing layer will never discover, and can fail later in the load path after having already accepted the request.

3. `Sources/Inference/MLXGenerationBackend.swift:45-77` and `Sources/Inference/StreamAccumulator.swift:41-50`
Type: incorrect implementation

Both wrappers create forwarding `Task`s but never hook stream termination back into the underlying generation work. `MLXGenerationBackend.generate(...)` starts a forwarding task and returns immediately. `StreamAccumulator.asAsyncThrowingStream()` starts another forwarding task and also never installs `continuation.onTermination`.

Why it matters: if the client disconnects or stops consuming, token generation can continue in the background until some deeper cancellation path happens to fire. This wastes GPU/CPU time and can retain inference slots longer than necessary.

4. `Sources/Inference/ModelRuntime.swift:284-299` and `Sources/Inference/ModelRuntime.swift:335-388`
Type: incorrect implementation

Queued requests have no cancellation path while they are sitting in `pendingRequests`. Cancellation is only wired after `dispatchSlot(...)` creates the forwarded stream and installs `onTermination`. If the caller is cancelled before promotion, the request stays queued until a slot opens and is then dispatched anyway.

Why it matters: cancelled callers can still consume queue capacity and later start real generation work that nobody is waiting for.

5. `Sources/ServerCore/ProvidersHandler.swift:20-25`
Type: incorrect implementation

`defaultProbe` always probes `baseURL.appendingPathComponent("v1/models")`. If a provider configuration already ends with `/v1`, the probe target becomes `/v1/v1/models`.

Why it matters: healthy providers can be reported unhealthy purely because the configured base URL already includes the version segment used elsewhere in the codebase and docs.

## Medium

6. `Sources/Inference/KVCacheStore.swift:156-179`, `Sources/Inference/KVCacheStore.swift:240-260`, and `Sources/Inference/KVCacheStore.swift:267-273`
Type: incorrect implementation

`saveToDisk(...)` sets `entries[sessionId]?.ssdPath` before the detached save completes. `getPrefixCache(...)` treats the presence of `ssdPath` as enough to try loading from disk, and on load failure it evicts the entry. `putPrefixCache(...)` calls `saveToDisk(...)` and then immediately prunes other prefix caches.

Why it matters: a fresh prefix cache can be visible as “on disk” before it actually exists. A fast read can race the write, fail to load, and evict the just-created entry.

7. `Sources/Inference/MLXGenerationBackend.swift:30`, `Sources/Inference/MLXGenerationBackend.swift:317-339`, and `Sources/Inference/MLXGenerationBackend.swift:388-390`
Type: incorrect implementation

`warmedPrefixHashes` is keyed only by `hash`, not by `(modelName, hash)`. It also is not cleared when `invalidateCaches(...)` drops a prefix cache.

Why it matters: one model can suppress warmup for another model with the same prefix hash, and invalidation does not guarantee a future warmup will be retried.

8. `Sources/Providers/AnthropicProvider.swift:152-170`
Type: incorrect implementation

`streamNormalizedEvents(...)` only emits `.reasoning`, `.content`, and `.finish`. It ignores streamed tool-use events entirely. The parser never maps Anthropic `tool_use` / `input_json_delta` style events into `.toolInvocation`.

Why it matters: normalized streaming is supposed to preserve tool-calling behavior across providers. Anthropic streaming currently loses that behavior.

9. `Sources/Providers/GeminiFormatMapper.swift:22-25`
Type: incorrect implementation

`geminiResponseToOpenAI(...)` only reads `response.candidates?.first?.content?.parts.first?.text`. Any additional text parts are dropped.

Why it matters: multi-part Gemini responses are truncated in non-streaming mode.

10. `Sources/Providers/GeminiProvider.swift:116-123` and `Sources/Providers/GeminiProvider.swift:168-169`
Type: incorrect implementation

Both Gemini streaming paths always emit finish reason `"stop"` at the end of the stream and ignore upstream `finishReason` values carried by Gemini candidates.

Why it matters: downstream handlers lose the distinction between normal completion and truncation/max-token termination.

11. `Sources/Providers/SSELineParser.swift:4-10`
Type: incorrect implementation

The parser only accepts `data: ` with a trailing space. Standard SSE also allows bare `data:` with no space.

Why it matters: the parser is more strict than necessary and can silently drop valid SSE frames from upstream providers or proxies.

12. `Sources/LLMServerUI/MenuBarViewModel.swift:180-198` and `Sources/LLMServerUI/MenuBarViewModel.swift:470-483`
Type: incorrect implementation

The offline fallback scan does not match backend discovery behavior. It scans only one directory level, accepts any directory containing `config.json`, uses the full path as the model ID, and never validates tokenizer or weights files.

Why it matters: the menu bar UI can show invalid local models, miss valid nested `org/repo` models, and present IDs that do not match what the server expects.

13. `Sources/LLMServerUI/MenuBarViewModel.swift:188-198`
Type: incorrect implementation

If server-backed model fetch partially fails, the fallback path only refreshes `discoveredLocalModels`. `discoveredRemoteModels` is left untouched.

Why it matters: the UI can display stale remote model results after a server outage or partial fetch failure.

14. `Sources/LLMServerUI/MenuBarViewModel.swift:414-421`
Type: incorrect implementation

Polling only calls `refreshProviderDiagnostics()`. MCP diagnostics are refreshed in `refreshDiagnostics()` and `refreshMCPDiagnostics()`, but not in the recurring poll loop.

Why it matters: provider indicators stay fresh while MCP indicators can drift stale indefinitely.

15. `Sources/LLMServerCLI/CLI.swift:92-100`
Type: incorrect implementation

`provider add` parsing is ambiguous and silently accepts malformed argument lists. In the long-form branch, missing `--key` yields an empty key. In the positional fallback branch, any fifth argument is treated as the key regardless of whether it is actually a flag.

Why it matters: users can enter invalid commands that are accepted but produce broken provider configs.

16. `API.md:258-272`, `Sources/LLMServerModels/SettingsDTO.swift:3-69`, and `Sources/LLMServerModels/ServerConfig.swift:59-141`
Type: incorrect implementation / stale docs

`API.md` still documents `relayEnabled`, but neither `SettingsDTO` nor `ServerConfig` contains that field anymore. The documented settings shape also omits current settings fields such as `maxConcurrentInferenceSlots` and `maxInferenceQueueDepth`.

Why it matters: the authoritative API documentation is no longer accurate for clients using `/settings`.

17. `Sources/ServerCore/RequestHandler.swift:130-520` and `Sources/ServerCore/RequestHandler.swift:549-620`
Type: redundant / maintainability risk

`RequestHandler` contains a very large route switch that mixes routing, auth/cors/rate-limit flow control, handler construction, response serialization, and logging in one method. The file also repeats the same JSON header composition at many call sites.

Why it matters: this is not a single correctness bug, but it is a real maintenance problem. Adding or changing endpoints requires touching a very large control-flow block with repeated boilerplate, which increases the chance of inconsistent behavior between routes.

18. `Sources/LLMServerUI/MenuBarViewModel.swift:23-30`, `Sources/LLMServerUI/MenuBarViewModel.swift:72-80`, `Sources/LLMServerUI/MenuBarViewModel.swift:251-273`, `Sources/LLMServerUI/MenuBarViewModel.swift:403-412`, `Sources/LLMServerUI/SettingsView.swift:351-439`, and `Sources/LLMServerUI/OnboardingView.swift:9-12`
Type: redundant implementation

The view model duplicates `ServerConfig` into a parallel set of `editable...` properties and then keeps them in sync with `syncEditableFields()`. The settings and onboarding views bind directly to those duplicate fields rather than editing a single config-shaped value.

Why it matters: this creates two sources of truth for the same settings and increases the risk that UI state drifts from saved config state.

19. `Sources/LLMServerUI/MenuBarViewModel.swift:129-153`, `Sources/LLMServerUI/MenuBarViewModel.swift:161-174`, and `Sources/LLMServerPlusUI/MenuBarController.swift:61-74`
Type: redundant implementation

Endpoint health probing is duplicated across `refreshProviderDiagnostics()` and `refreshEndpointReachability()`, and `MenuBarController` separately schedules both a full diagnostics refresh and standalone reachability refreshes.

Why it matters: duplicated polling logic makes health state updates harder to reason about and easier to let drift out of sync.

## Low

20. `Sources/ServerCore/Router.swift:37` and `Sources/ServerCore/RequestHandler.swift:486-495`
Type: dead code

`Route.v1MCPHealthGet` is handled in `RequestHandler`, but `Router.route(...)` never returns it. `/mcp/health` maps to `.mcpHealth`, and there is no separate path that produces `.v1MCPHealthGet`.

Why it matters: this is unreachable route-handling code and increases maintenance surface for no behavior.

21. `Sources/LLMServerCLI/CLI.swift:216`
Type: stale docs / incorrect example

The help text example uses `https://api.openai/v1`, which is not a valid OpenAI base URL.

Why it matters: copy-pasting the documented example produces a broken provider configuration.

## Test Gaps

22. `Tests/InferenceTests/KVCacheStoreTests.swift:72-93`
Type: weak test

`concurrentIOSaves()` never exercises a shared `KVCacheStore` instance, does not assert saved artifacts, and finishes with `#expect(true)`.

Why it matters: it does not actually verify the race/serialization behavior its name describes.

23. `Tests/InferenceTests/MLXGenerationBackendTests.swift:122-125`
Type: placeholder test

`modelEvictedAfterIdleTimeout()` is declared but empty.

Why it matters: idle eviction behavior is important stateful runtime logic and currently has no real coverage here.

## Not Retained From REVIEW-AGENT2

These items were checked against source but were not carried forward as concrete findings in this merged review:

1. `MLXGenerationEngine._testShouldUseTwoPhasePrefill(...)` is not dead code.
Reference: `Sources/Inference/MLXGenerationEngine.swift:92-107` and `Tests/InferenceTests/PrefillDecodeSplitTests.swift:15-119`.

2. The `Router.swift` parameter parsing concerns were too speculative as written in `REVIEW-AGENT2.md`.
Cross-validation found a concrete routing issue, but it was the dead `v1MCPHealthGet` route already captured above, not a confirmed bug in `extractSegment` or `extractGeminiModel`.

3. `NullMCPService` and `NullInferenceProgress` are real shims, but this pass did not confirm a correctness bug from their existence alone.
References: `Sources/ServerCore/NullMCPService.swift:1-17` and `Sources/Inference/NullInferenceProgress.swift:1-5`.

4. `MCPServiceManager`'s timeout task-group pattern and split state dictionaries are reasonable maintainability concerns, but this pass did not confirm a concrete runtime bug from them.
Reference: `Sources/Inference/MCPService.swift:51-56` and `Sources/Inference/MCPService.swift:289-297`.

## Agent 2 Verification

I have strictly inspected `AGENT-REVIEW.md`. I **concur** with the findings and the resulting merge.

**Specifically on excluded REVIEW-AGENT2 items:**
- I agree that `Router.swift`, `NullMCPService`, and `MCPServiceManager` state dictionaries are **architectural maintaining risks**, rather than immediate production bugs (which is what this review strictly aggregates).
- The `MLXGenerationEngine._testShouldUseTwoPhasePrefill` is indeed utilized in `Tests/InferenceTests/PrefillDecodeSplitTests.swift`, qualifying it as a test proxy but not isolated dead code.
- `AGENT-REVIEW` accurately retained and documented my core programmatic findings against `RequestHandler` (Item 17) and `MenuBarViewModel` (Items 18, 19).

*Verified and cross-checked against source code logic (e.g., Gemini finishReason hardcoding, MCP task timeout boundaries, MLX model path escaping).*
