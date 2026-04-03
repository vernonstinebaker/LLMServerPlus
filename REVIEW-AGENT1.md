# REVIEW-AGENT1

Scope: file-by-file audit for dead, redundant, or incorrectly implemented code. No production code changed during this review pass.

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

Both wrappers create forwarding `Task`s but never hook stream termination back into the underlying generation work. `MLXGenerationBackend.generate(...)` starts a detached forwarding task and returns immediately. `StreamAccumulator.asAsyncThrowingStream()` starts another forwarding task and also never installs `continuation.onTermination`.

Why it matters: if the client disconnects or stops consuming, token generation can continue in the background until some deeper cancellation path happens to fire. This wastes GPU/CPU time and can retain inference slots longer than necessary.

4. `Sources/Inference/ModelRuntime.swift:284-299` and `Sources/Inference/ModelRuntime.swift:335-388`
Type: incorrect implementation

Queued requests have no cancellation path while they are sitting in `pendingRequests`. Cancellation is only wired after `dispatchSlot(...)` creates the forwarded stream and installs `onTermination`. If the caller is cancelled before promotion, the request stays queued until a slot opens and is then dispatched anyway.

Why it matters: cancelled callers can still consume queue capacity and later start real generation work that nobody is waiting for.

5. `Sources/ServerCore/ProvidersHandler.swift:20-25`
Type: incorrect implementation

`defaultProbe` always probes `baseURL.appendingPathComponent("v1/models")`. If a provider configuration already ends with `/v1`, the probe target becomes `/v1/v1/models`.

Why it matters: healthy providers can be reported unhealthy purely because the configured base URL already includes the version segment used everywhere else in the codebase and docs.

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

## Low

17. `Sources/ServerCore/Router.swift:37` and `Sources/ServerCore/RequestHandler.swift:486-495`
Type: dead code

`Route.v1MCPHealthGet` is handled in `RequestHandler`, but `Router.route(...)` never returns it. `/mcp/health` maps to `.mcpHealth`, and there is no separate path that produces `.v1MCPHealthGet`.

Why it matters: this is unreachable route-handling code and increases maintenance surface for no behavior.

18. `Sources/LLMServerCLI/CLI.swift:216`
Type: stale docs / incorrect example

The help text example uses `https://api.openai/v1`, which is not a valid OpenAI base URL.

Why it matters: copy-pasting the documented example produces a broken provider configuration.

## Test Gaps

19. `Tests/InferenceTests/KVCacheStoreTests.swift:72-93`
Type: weak test

`concurrentIOSaves()` never exercises a shared `KVCacheStore` instance, does not assert saved artifacts, and finishes with `#expect(true)`.

Why it matters: it does not actually verify the race/serialization behavior its name describes.

20. `Tests/InferenceTests/MLXGenerationBackendTests.swift:122-125`
Type: placeholder test

`modelEvictedAfterIdleTimeout()` is declared but empty.

Why it matters: idle eviction behavior is important stateful runtime logic and currently has no real coverage here.
