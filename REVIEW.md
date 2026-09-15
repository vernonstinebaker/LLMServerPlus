# LLMServerPlus Code Review

Reviewed 2026-09-15. Scope: the Swift package, macOS UI, server, inference, provider, MCP, persistence, tests, and CI configuration. This is a review only; no application code was changed.

## Verification pass (2026-09-15)

A second reading re-checked every finding below against the current tree (HEAD `6883a3c`, with the Phase 32 session-carried-prefix-cache work merged) and re-ran the project's own quality gates. **No application code was changed by this pass either.** Annotations use this legend:

| Marker | Meaning |
| --- | --- |
| **Confirmed** | Evidence matches the code exactly as cited. |
| **Confirmed (corrected)** | The defect stands; a cited line number/value/scope was inaccurate and is corrected in the note. |
| **Confirmed (extended)** | The defect stands and new evidence widens it beyond the original write-up. |

**Outcome:** all ten findings stand. Three cited details were corrected (diagnostics poll interval, the `shouldCompactPersistedFile` call site, and the `@ObservedObject` line numbers); three findings are broader than described (provider parameter loss, provider URL validation, compiler warning inventory); and three new findings were added (N1–N3). A later verification note also moved Insights log-poll ownership from the 10-second diagnostics loop to the five-second Insights `.task` (see P2-3 and N15).

**Line-number convention:** several P3 citations point at the `struct X: View` declaration line while the `@ObservedObject` property sits on the following line. Where that happens the corrected line is given in the note — the described code has not moved.

## Independent full-tree pass (2026-09-15)

A third, independent reading of the current tree (still HEAD `6883a3c`; working tree dirty only for this `REVIEW.md`). Scope was the whole application — ServerCore, Inference, Providers, UI/CLI, models, tests, `API.md`, `Package.swift`, `project.yml`, and CI — looking specifically for dead/redundant code and architectural-pattern problems the first two passes did not treat as first-class findings. **No application code was changed.** Quality gates were not re-run; they were already green on this SHA in the verification pass.

Same legend as above, plus:

| Marker | Meaning |
| --- | --- |
| **Corrected (claim was wrong)** | A previous note is inaccurate; the cited code does not do what the note said. The surrounding defect may still stand. |

**Outcome of this pass**

- All original P1–P3 findings and N1–N3 still stand.
- One previously accepted exception is **wrong**: `MCPService.swift`'s `Task.detached` is **not** a long-lived proxy loop. `startProxyServer()` is a no-op; every `handleProxyRequest` spins a new SDK `Server` + detached `waitUntilCompleted()` (see N6).
- P3 connection-close is **overstated**: MCP *finite* JSON responses neither send `Connection: close` nor close the channel (see note on that finding).
- Twelve additional findings (N4–N15) cover reload/shutdown lifecycle, MCP proxy lifetime, session-cache keying, DFlash/BatchEngine wiring, provider streaming, management-API secrets, UI split-brain, and documentation/CI drift.
- Dead code beyond N2: empty `startProxyServer()`, unused `GenerationSessionManager.loadModel` / `unloadModel(name:)`, unused `isVLM`/`isEmbedding` locals. Periphery still would not have found these. `DistributedInferenceModels.swift` and Foundation Models *fields* are live API surface over stubs, not dead files.

## Final pass (2026-09-15)

A fourth reading of this document against the same tree (HEAD `6883a3c`). The goal is to make the review *usable*: fix document errors, qualify overstated claims, and give a single inventory. **No application code was changed. Quality gates were not re-run.**

### Document corrections

| Item | What was wrong | What is true |
| --- | --- | --- |
| Verification-pass “four cited details” | Counted four, listed three groups | Three line/value corrections, plus a later Insights-poll ownership note |
| N1 → “see N15” | Idle-eviction race pointed at N15 | N15 is UI polling. Idle eviction belongs on N1 |
| N3 “holds an inference slot” | Treated inner `Task` leak as a scheduler-slot leak | `GenerationSessionManager` releases `activeTasks` when the outer stream is cancelled (`cleanupGeneration`). The remaining leak is the inner MLX/`URLSession` producer and the session KV it keeps mutating (N1) |
| N3 severity | Labelled P3 | Raised to **P2** (unowned producer + remote token billing). Slot claim above is the caveat |
| N7 “diagnostics report unused strategy” | Cited `lastAppliedDraftStrategy` | That field is `#if DEBUG \|\| ENABLE_TESTING` only. Production `/diagnostics/runtime` still reports the *resolved* strategy from `SpeculativeDecodingResolver`, which is updated **before** generation and does not observe whether `TokenIterator` consumed `draftStrategy` |
| N14 “Settings UI exposes distributed knobs” | Implied a UI control | No `distributed` string in `Sources/LLMServerUI`. The stub is `ServerConfig` / `SettingsDTO` / `GET /settings` JSON only |
| N13 CLI flags | Read as if the CLI omitted `mcp-bridge` / slot flags | `CLI.swift` help already lists them (`mcp-bridge`, `--max-concurrent-slots`, `--max-queue-depth`). The drift is **`API.md`**, not the CLI help |
| P1 URL “probe already validates” | Implied the health path is a complete template | It validates `URL(string:)` only. Probe auth is always Bearer and `<500` counts as healthy (N9) |
| P2-3 Evidence `:83` | Left on the pre-correction line after the verification note moved it | `shouldCompactPersistedFile: false` is [LLMServer.swift:84–87](Sources/ServerCore/LLMServer.swift#L84) |
| P3-1 Evidence struct lines | Left on `struct …: View` after the property-line correction | `@ObservedObject` is the following line in each file (46 / 6 / 5 / 5 / 5) |

### Severity calibration

- Original four P1s stand. N4 stays P1: `llmserverplus reload` on a fresh connection persists **live memory over disk**, so edits to `config.json` that were never applied are lost without error. Reverting *already-applied live* settings still requires a long-lived connection holding a stale snapshot (MCP JSON keep-alive / SSE), which is the less common path under `Connection: close`.
- Do not promote default `allowedOrigins: ["*"]` to P1. CORS here is a browser *read* filter, not an execution ACL. The remote-management exposure is `--expose` with `authToken == nil`.
- N5–N12 stay P2. N13–N15 stay P3. N3 is now P2 as above.

### Findings inventory

| ID | Sev | One-line | Status |
| --- | --- | --- | --- |
| P1-1 | P1 | Unbounded HTTP body / `Content-Length` allocation before auth | Confirmed (extended) |
| P1-2 | P1 | Provider `URL(string:)!`; Gemini key/model interpolation | Confirmed (extended); probe URL-parse is the template, not probe auth (N9) |
| P1-3 | P1 | Remote routing drops penalties/logprobs/thinking; Anthropic/Gemini drop tools | Confirmed (extended); streaming tool deltas also dropped (N8) |
| P1-4 | P1 | `ConfigBox` data race + per-connection stale auth/CORS/MCP | Confirmed; HTTP `/reload` persists that snapshot (N4) |
| P2-1 | P2 | MCP `writeStream` `Task.detached` not cancelled | Confirmed; MCPService “accepted exception” **withdrawn** (N6) |
| P2-2 | P2 | Plaintext keys, no `0600`, `/providers` returns keys | Confirmed (extended by N10) |
| P2-3 | P2 | Unbounded `inference-log.jsonl`; `/log` returns all 5,000 | Confirmed; API order vs store; Insights 5s poll (N15) |
| P2-4 | P2 | Compiler warnings / `nonisolated(unsafe)` / unused `engine` | Confirmed; unused `engine` is N7 |
| P3-1 | P3 | Coarse `ObservableObject` + 1,458-line `SettingsView` | Confirmed; `@ObservedObject` wrapper itself is correct |
| P3-2 | P3 | Ordinary JSON `Connection: close` | Confirmed (corrected): three policies, not one |
| N1 | P2 | Session KV published pre-completion; empty `sessionId`; per-turn hint; unload leak | Confirmed (extended) |
| N2 | P3 | Dead `consumeCarriedGeneration` would clobber caches | Confirmed |
| N3 | P2 | Unowned generation/provider stream tasks | Confirmed (extended); slot leak overstated |
| N4 | P1 | `POST /reload` ≠ SIGHUP; can overwrite disk | Confirmed; common case is live→disk, not stale→live |
| N5 | P2 | Shutdown `exit(0)` before documented 200 | Confirmed; API.md:154 claims the opposite |
| N6 | P2 | New MCP SDK `Server` per HTTP request | Confirmed; test fixture at `MCPProxyIntegrationTests.swift:587–685` shows the intended retain/stop lifecycle |
| N7 | P2 | DFlash v1 / DDTree discard `BatchEngine` | Confirmed; in-tree comment at `:442–447` is the smoking gun |
| N8 | P2 | Streaming `ToolCall` deltas cannot decode | Confirmed |
| N9 | P2 | Probe auth/type/embeddings/priority/Gemini system | Confirmed |
| N10 | P2 | `/settings` token, `/mcp/servers` headers, UI has no Bearer | Confirmed; overlaps P2-2 |
| N11 | P2 | Provider mutations skip `editableConfig`; Save can drop keys | Confirmed |
| N12 | P2 | UI Stop/cancel does not own every reachable server | Confirmed |
| N13 | P3 | `API.md` missing embeddings + CLI flags; CI image vs package | Confirmed; CLI help itself is complete |
| N14 | P3 | Distributed / Foundation Models stub API surface | Confirmed; **not** a Settings UI control |
| N15 | P3 | 5s Insights + 10s diagnostics + 30s menu-bar polls | Confirmed |

No additional product findings were added in this pass. Several claims above were narrowed rather than expanded.

## Phase 43 disposition (2026-09-15)

Remediation track Phases 35–42. Phase 43 closeout on `main` after `d63f774`.
Owner for accepted/deferred items: repository maintainer (`vds`), 2026-09-15.

| ID | Sev | Disposition | Evidence |
| --- | --- | --- | --- |
| P1-1 | P1 | **Fixed** (Phase 35) | `maxBodySizeBytes`, `413` before dispatch; `RequestHandlerTests` oversized/chunked/malformed length cases |
| P1-2 | P1 | **Fixed** (Phase 35/37) | Provider URL parse without `!`; `ToolingConfigTests` scans Sources for `URL(string:)!`; health-probe template hoisted |
| P1-3 | P1 | **Fixed** (Phase 37) | Provider contract + capability errors; `ProviderContractTests`, Anthropic/Gemini tool mapping |
| P1-4 | P1 | **Fixed** (Phase 36/41) | `ConfigBox` live config; `MCPServiceBox` per-request MCP; `HTTPConnectionReuseTests.reusedConnectionObservesMCPDisable` |
| P2-1 | P2 | **Fixed** (Phase 38) | MCP proxy retain/stop; `MCPProxyIntegrationTests` shared SDK server |
| P2-2 | P2 | **Fixed** (Phase 38/40) | Management redaction; `ManagementSecretBoundaryTests`; UI `authorizedRequest` Bearer |
| P2-3 | P2 | **Fixed** (Phase 41) | Newest-first pages + `nextCursor`; `RequestLogStoreTests`, `LogFetchIntegrationTests`, Insights `limit=100` |
| P2-4 | P2 | **Fixed** (Phase 39) with **accepted residual** | DFlash/BatchEngine wiring and owned streams. Remaining compiler diagnostics, if any, are recorded in the Phase 43 gate note rather than treated as open P1 |
| P3-1 | P3 | **Accepted risk** (2026-09-15) | Poll coordinator landed (Phase 41). Narrower `@Observable` splits deferred until invalidation is measured |
| P3-2 | P3 | **Fixed** (Phase 41) | `HTTPConnectionPolicy` keep-alive + FIFO; `HTTPConnectionReuseTests` |
| N1 | P2 | **Fixed** (Phase 39) / **deferred upstream** | Carried session KV route disabled. Revisit only if mlx-swift-lm ships prefix-aware prefill (Phase 32 Watch) |
| N2 | P3 | **Fixed** (Phase 39) | `consumeCarriedGeneration` and `SessionPrefixCacheStore` deleted |
| N3 | P2 | **Fixed** (Phase 37/39) | `onTermination` stream ownership; provider + local cancellation tests |
| N4 | P1 | **Fixed** (Phase 36) | `reloadFromDisk` vs `applyConfig`; `LLMServerReloadTests` |
| N5 | P2 | **Fixed** (Phase 40/41) | Shutdown flushes then terminates; `HTTPConnectionReuseTests` shutdown cases |
| N6 | P2 | **Fixed** (Phase 38) | Same as P2-1 |
| N7 | P2 | **Fixed** (Phase 39) | AR uses `BatchEngine.generate`; DFlash/DDTree take strategy-aware path; `DFlashV1DDTreeLiveValidationTests` |
| N8 | P2 | **Fixed** (Phase 37) | Streaming tool-call decode; provider stream tests |
| N9 | P2 | **Fixed** (Phase 37) | Typed capability errors, probe auth/type; embeddings `400` for remote ids |
| N10 | P2 | **Fixed** (Phase 38/40) | Same as P2-2 |
| N11 | P2 | **Fixed** (Phase 40) | Provider mutations update `editableConfig`; `MenuBarViewModelMutationConsistencyTests` |
| N12 | P2 | **Fixed** (Phase 40) | UI stop/cancel owns reachable servers; `MenuBarAppProcessTests` |
| N13 | P3 | **Fixed** (Phase 42) | `APIManifestTests`, `ToolingConfigTests`; CI `macos-26`; `project.yml` 26.0 / Swift 6.2 |
| N14 | P3 | **Fixed** (Phase 42) | `DistributedInferenceDiagnostics.evaluationOnly`; `CapabilityHonestyTests` / `CapabilityHonestyUITests` |
| N15 | P3 | **Fixed** (Phase 41) | Lifecycle poll coordinator; `MenuBarViewModelPollingTests` |

Upstream-gated (not defects in this tree): Phase 32 prefix-aware prefill; Phase 34 NAX metallib. Do not treat Periphery unused reports as deletions until `Scripts/periphery-isolated.sh` retain-check stays green and remaining findings are reviewed.

## Executive summary

The project has a strong overall shape: clear module boundaries, extensive unit and integration coverage, consistent formatting, and a well-factored local-model discovery layer. The highest risks are in untrusted HTTP input handling, live configuration ownership, and the remote-provider adaptation path. In particular, the server can allocate arbitrarily large request buffers from a client-controlled header, configuration reads cross actor/event-loop boundaries without synchronization, and several documented OpenAI-style request controls disappear when a request is routed to a remote provider.

There are also several maintainability problems that will make the system progressively harder to operate: fire-and-forget streaming work, plaintext provider credentials, an unbounded inference-history file, compiler concurrency warnings hidden behind unsafe annotations, and a very coarse SwiftUI observation boundary.

**Independent-pass addition:** the next-highest operational risks after those are (1) `POST /v1/reload` not matching SIGHUP and overwriting disk with live memory, (2) the MCP proxy constructing a new SDK server per HTTP request, (3) session-carried KV caches keyed by an empty `sessionId` and a per-turn hint, and (4) the UI's `config` / `editableConfig` / disk / live-server four-way split, which can drop provider credentials on Save.

Use the [findings inventory](#findings-inventory) in the Final pass as the working index; the sections below retain original write-ups plus later annotations.

## Findings

### P1 — Unbounded HTTP request buffering enables trivial memory exhaustion

**Verification (2026-09-15): Confirmed (extended).** Allocation at [RequestHandler.swift:115](Sources/ServerCore/RequestHandler.swift#L115), appends at [:120–126](Sources/ServerCore/RequestHandler.swift#L120), `Data` copy at [:162–166](Sources/ServerCore/RequestHandler.swift#L162) — all exactly as cited. A search of `Sources/` for `maxBodySize`, `maxRequestSize`, `413`, and `payloadTooLarge` returns no matches, so no limit exists anywhere in the pipeline. Two aggravating details: (1) the allocation happens in the `.head` branch, i.e. **before** the auth check at [:147–157](Sources/ServerCore/RequestHandler.swift#L147), so an unauthenticated client can trigger it; (2) the buffer lives in per-connection `RequestState` ([:99–103](Sources/ServerCore/RequestHandler.swift#L99)) and is only released at `.end`, so N concurrent oversized requests multiply the cost. `--expose` reaches this code path remotely (`listenHost = 0.0.0.0`, [ServerConfig.swift:123](Sources/LLMServerModels/ServerConfig.swift#L123), [:347](Sources/LLMServerModels/ServerConfig.swift#L347)).

**Evidence:** [RequestHandler.swift](Sources/ServerCore/RequestHandler.swift#L109) allocates a `ByteBuffer` at the complete client-provided `Content-Length` before receiving any bytes. It then appends every incoming body chunk at [lines 120–126](Sources/ServerCore/RequestHandler.swift#L120), converts the completed buffer into another `Data` allocation at [lines 162–166](Sources/ServerCore/RequestHandler.swift#L162), and has no maximum body size anywhere in the HTTP pipeline.

**Impact:** A client can send a huge `Content-Length` and cause a large immediate allocation, or omit it/use chunked transfer and grow the buffer without bound. This is a denial-of-service issue on a loopback server and becomes remotely exploitable when `--expose` is used. The buffering also makes normal large requests consume at least two in-memory copies.

**Recommendation:** Define a conservative server-wide maximum request size, reject invalid/oversized `Content-Length` with `413 Payload Too Large` before allocation, count bytes for chunked requests, and close the channel once the limit is crossed. Give endpoints with genuinely larger needs an explicit, separately tested limit rather than relying on a global unlimited buffer.

**Missing coverage:** Add endpoint-level tests for oversized declared length, chunked overflow, malformed/negative length, and a request just below the limit.

### P1 — Provider URLs are not validated and several code paths can crash on invalid configuration

**Verification (2026-09-15): Confirmed (extended).** All eight force unwraps are present at the cited lines (OpenAI 26/50, Anthropic 26/53/81/151, Gemini 26/50); [GeminiProvider.swift:26](Sources/Providers/GeminiProvider.swift#L26) additionally places the raw key in the query string and [:50](Sources/Providers/GeminiProvider.swift#L50) interpolates the client-supplied model id into the path unescaped. The UI check is the nonempty test at [MenuBarViewModel.swift:401–403](Sources/LLMServerUI/MenuBarViewModel.swift#L401). One useful counter-example: the **health-probe path already validates correctly** — `ProvidersHandler.probeRequest` ([ProvidersHandler.swift:22–35](Sources/ServerCore/ProvidersHandler.swift#L22)) trims the base URL, uses `URL(string:)` with a `nil` guard, and reports `"invalid base URL"`. The fix is therefore to hoist that existing *URL-parse* approach to the inference/model-list paths rather than to invent validation. Do **not** hoist the rest of the probe: it always sends Bearer and treats HTTP `< 500` as reachable (N9). Coverage gap confirmed: every provider test supplies a well-formed `https://…` base URL, and `Tests/` contains no malformed-URL, reserved-character-key, or path-encoding case.

**Evidence:** Provider configuration accepts an arbitrary `baseURL` in [ProvidersHandler.swift](Sources/ServerCore/ProvidersHandler.swift#L87) and the UI only checks that it is nonempty in [MenuBarViewModel.swift](Sources/LLMServerUI/MenuBarViewModel.swift#L401). The providers subsequently force-unwrap constructed URLs:

- [OpenAIProvider.swift](Sources/Providers/OpenAIProvider.swift#L26) and [line 50](Sources/Providers/OpenAIProvider.swift#L50)
- [AnthropicProvider.swift](Sources/Providers/AnthropicProvider.swift#L26), [line 53](Sources/Providers/AnthropicProvider.swift#L53), [line 81](Sources/Providers/AnthropicProvider.swift#L81), and [line 151](Sources/Providers/AnthropicProvider.swift#L151)
- [GeminiProvider.swift](Sources/Providers/GeminiProvider.swift#L26) and [line 50](Sources/Providers/GeminiProvider.swift#L50)

**Impact:** A malformed enabled provider (for example a URL with whitespace) can turn a model-list, health, or inference request into a process trap rather than a recoverable configuration error. Gemini additionally interpolates the key and model directly into a URL string, so reserved characters are not safely encoded and the key appears in the request URL.

**Recommendation:** Parse and validate provider URLs at configuration boundaries; require HTTPS for non-loopback providers; construct endpoints with `URLComponents`/path components/query items; and make provider request construction throwing so failures become a structured `400` at save time or a controlled provider error at runtime.

**Missing coverage:** Test malformed URLs, a key containing reserved URL characters, a model ID requiring path encoding, and provider upsert rejection without replacing the last valid configuration.

### P1 — Remote-provider routing silently drops supported chat controls

**Verification (2026-09-15): Confirmed (extended — notably wider than described).** The `ProviderAdapter` subset at [ModelServiceRouter.swift:205–219](Sources/ServerCore/ModelServiceRouter.swift#L205) and the two `OpenAIProvider` rebuilds ([63](Sources/Providers/OpenAIProvider.swift#L63), [95](Sources/Providers/OpenAIProvider.swift#L95)) drop exactly the listed fields. Beyond that, **Anthropic and Gemini also drop `tools` and `toolChoice` entirely**: `AnthropicFormatMapper.openAIRequestToAnthropic` ([AnthropicFormatMapper.swift:31–38](Sources/Providers/AnthropicFormatMapper.swift#L31)) never sets the `tools`/`toolChoice` properties that `AnthropicModels.MessagesRequest` defines ([AnthropicModels.swift:14–15](Sources/LLMServerModels/AnthropicModels.swift#L14)), and Gemini builds its body with only `contents` + `generationConfig` ([GeminiProvider.swift:61](Sources/Providers/GeminiProvider.swift#L61), [88](Sources/Providers/GeminiProvider.swift#L88), [171](Sources/Providers/GeminiProvider.swift#L171)); `GeminiFormatMapper` has no tool mapping at all. OpenAI-compatible upstreams *do* keep tools ([OpenAIProvider.swift:73–74](Sources/Providers/OpenAIProvider.swift#L73)), so behaviour differs by provider, not just by local vs. remote — and server-side agentic/MCP loops over Anthropic or Gemini models silently lose their tool definitions. Coverage gap confirmed: `grep` for `repetitionPenalty|presencePenalty|logprobs|thinkingBudget` across `Tests/ProviderTests` and `Tests/ServerCoreTests` returns **no matches**, and `ModelServiceRouterTests` asserts only `includeReasoning` propagation.

**Evidence:** `ChatCompletionRequest` has a broad request surface including session ID, penalties, speculative settings, logprobs, and thinking budget at [OpenAIModels.swift](Sources/LLMServerModels/OpenAIModels.swift#L4). Yet `ProviderAdapter.upstreamRequest` recreates it with only a subset at [ModelServiceRouter.swift](Sources/ServerCore/ModelServiceRouter.swift#L205). It drops `sessionId`, `repetitionPenalty`, `presencePenalty`, `frequencyPenalty`, `draftModel`, `numDraftTokens`, `draftStrategy`, `drafterPath`, `blockSize`, `branchingBudget`, `logprobs`, `topLogprobs`, and `thinkingBudget`.

The problem is repeated in `OpenAIProvider`: its non-streaming and streaming request rebuilds at [OpenAIProvider.swift](Sources/Providers/OpenAIProvider.swift#L63) and [line 95](Sources/Providers/OpenAIProvider.swift#L95) drop the same controls. Gemini does a separate partial mapping at [GeminiProvider.swift](Sources/Providers/GeminiProvider.swift#L61), [line 88](Sources/Providers/GeminiProvider.swift#L88), and [line 171](Sources/Providers/GeminiProvider.swift#L171).

**Impact:** Identical API requests have materially different behavior depending on whether the model ID is local or provider-prefixed, with no warning or capability error. In particular, OpenAI-compatible upstreams never receive the penalties or logprob controls that this server accepts and tests thoroughly for local inference.

**Recommendation:** Preserve the complete request when the upstream protocol is OpenAI-compatible, changing only the provider prefix and `stream` value where necessary. For protocols that cannot represent a field, explicitly validate and return a documented unsupported-parameter error, or record the intentional mapping in a provider capability layer.

**Missing coverage:** Add round-trip/body-inspection tests for every supported `ChatCompletionRequest` field through `ModelServiceRouter` and each provider. The present tests heavily verify local propagation but do not protect the remote path.

**Independent pass: Confirmed (extended).** OpenAI-compat streaming tools are also broken in practice: required `ToolCall.id`/`name` cannot decode incremental deltas, and `try?` drops them (N8). Enabling any remote provider also strips request **priority** for local chat (N9). Inbound Anthropic→OpenAI *does* map tools — the hole is outbound proxy only.

### P1 — Live configuration crosses isolation domains unsafely and existing connections retain stale dependencies

**Verification (2026-09-15): Confirmed.** `ConfigBox` at [LLMServer.swift:8](Sources/ServerCore/LLMServer.swift#L8); actor writes at [:118–119](Sources/ServerCore/LLMServer.swift#L118), [:176–177](Sources/ServerCore/LLMServer.swift#L176), [:283–284](Sources/ServerCore/LLMServer.swift#L283); unsynchronized read in the `@Sendable` closure at [:240–243](Sources/ServerCore/LLMServer.swift#L240); per-channel dependency capture at [:246–261](Sources/ServerCore/LLMServer.swift#L246). One clarifying detail: `RequestHandler` carries **two** sources of truth — an immutable per-connection `config` snapshot ([RequestHandler.swift:11](Sources/ServerCore/RequestHandler.swift#L11), set at [:45](Sources/ServerCore/RequestHandler.swift#L45)) used for auth and CORS ([:134](Sources/ServerCore/RequestHandler.swift#L134), [:140](Sources/ServerCore/RequestHandler.swift#L140)), and the live `getConfig` closure ([:58](Sources/ServerCore/RequestHandler.swift#L58)) used by the settings/providers handlers. So auth, CORS, and MCP-enabled policy changes take effect only for **newly opened** connections, while settings/provider mutations are visible immediately — i.e. the staleness is per-connection and indefinite, not per-request. Because ordinary JSON responses close the connection (P3-2), ordinary clients re-snapshot constantly and rarely observe the staleness; persistent MCP connections and streams are the ones that pin the old policy.

**Evidence:** `ConfigBox` is mutable shared state explicitly marked `@unchecked Sendable` at [LLMServer.swift](Sources/ServerCore/LLMServer.swift#L8). The `LLMServer` actor writes `configBox.config` at [lines 118–119](Sources/ServerCore/LLMServer.swift#L118), [176–178](Sources/ServerCore/LLMServer.swift#L176), and [283–284](Sources/ServerCore/LLMServer.swift#L283), while the NIO-side `@Sendable` closure reads it directly at [lines 240–243](Sources/ServerCore/LLMServer.swift#L240). There is no actor hop, lock, atomic snapshot, or event-loop confinement.

Each newly opened channel also captures a full snapshot of `config`, `modelService`, and `mcpService` into `RequestHandler` at [lines 246–261](Sources/ServerCore/LLMServer.swift#L246). Updating configuration replaces services in the actor, but existing handlers keep their original services and their original authorization/CORS/MCP-enabled configuration.

**Impact:** This is a real Swift concurrency data race rather than merely a strict-concurrency annotation problem. Configuration reads can observe incoherent state during a mutation. Persistent MCP connections can continue using the prior MCP service and policy after a reload; the behavior of other existing connections also depends on whether the handler closes the particular response.

**Recommendation:** Make configuration access a safe immutable snapshot mechanism (for example an actor-provided snapshot bridged onto each event loop, or a lock-protected immutable box) and have request dispatch resolve the current dependency snapshot per request. Define an explicit reload policy for streams: either drain/close existing streams and connections, or keep old services alive until their requests finish.

**Missing coverage:** Add a concurrency stress test that issues settings/provider/MCP updates while serving requests on multiple connections, plus a persistent-MCP connection test proving the documented reload semantics.

**Independent pass:** HTTP `POST /reload` feeds this same per-connection snapshot into `applyConfig` and persists it (N4). Combined with P1-4, a long-lived connection can revert live settings. `applyConfig` also assigns `config`/`configBox` *before* `persist` ([LLMServer.swift:176–178](Sources/ServerCore/LLMServer.swift#L176)); a thrown persist leaves memory and disk split.

### P2 — MCP proxy streaming is detached from request/channel cancellation

**Verification (2026-09-15): Confirmed.** `Task.detached` at [MCPTransportAdapter.swift:142](Sources/ServerCore/MCPTransportAdapter.swift#L142); the only liveness check is inside the scheduled write at [:146–152](Sources/ServerCore/MCPTransportAdapter.swift#L146); [RequestHandler.swift:989–991](Sources/ServerCore/RequestHandler.swift#L989) cancels only `requestTask`, which has already returned. The contrast with the streaming handlers is real: [OpenAIHandler.swift:167–200](Sources/ServerCore/OpenAIHandler.swift#L167) uses a `withTaskGroup` plus an `isChannelActive` monitor and cancels both children. Two additions: the detached task never checks `Task.isCancelled`, and its `catch` swallows the error ([:154–156](Sources/ServerCore/MCPTransportAdapter.swift#L154)), so an upstream that never terminates keeps the task alive with no bound.

**Independent pass: Corrected (claim was wrong) on the MCPService “accepted exception.”** [MCPService.swift:278](Sources/Inference/MCPService.swift#L278) is **not** a long-lived process-wide loop. `startProxyServer()` is an empty body ([MCPService.swift:187](Sources/Inference/MCPService.swift#L187)) still invoked from [CLICommandRunner.swift:244](Sources/LLMServerPlus/CLICommandRunner.swift#L244) and [LLMServer.swift:140](Sources/ServerCore/LLMServer.swift#L140)/[:193](Sources/ServerCore/LLMServer.swift#L193). `handleProxyRequest` ([MCPService.swift:239–287](Sources/Inference/MCPService.swift#L239)) constructs a **new** SDK `Server` + `StatelessHTTPServerTransport` on every HTTP request, then `Task.detached { server.start(...); waitUntilCompleted() }`. Nothing calls `server.stop()`. Treat that site as the same class of defect as the adapter (see N6), not as an exception.

**Evidence:** `MCPTransportAdapter.writeStream` starts an unstructured `Task.detached` at [MCPTransportAdapter.swift](Sources/ServerCore/MCPTransportAdapter.swift#L142). The task continues consuming the upstream `AsyncThrowingStream` after its client channel becomes inactive; the only channel check is inside the scheduled write at [lines 146–152](Sources/ServerCore/MCPTransportAdapter.swift#L146). `RequestHandler.channelInactive` can cancel only its stored request task at [RequestHandler.swift](Sources/ServerCore/RequestHandler.swift#L989), but `handleRequest` has already returned after launching the detached task.

**Impact:** A disconnected client can leave an upstream MCP stream and task running until the upstream completes. Repeated disconnects can accumulate work, sockets, and tool-server pressure. It also bypasses the normal structured cancellation used by the OpenAI and Anthropic streaming handlers.

**Recommendation:** Own the forwarding task in request state, bind its lifetime to channel inactivity and stream termination, and propagate cancellation upstream. Avoid `Task.detached` here; it removes the useful request lifetime and actor context.

**Missing coverage:** Open a long-lived MCP stream, disconnect the client, and assert that upstream iteration and the forwarding task are cancelled promptly.

### P2 — Provider credentials are stored as plaintext configuration without a file-permission guarantee

**Verification (2026-09-15): Confirmed.** `apiKey` as a plain `Codable` field at [RemoteProviderConfig.swift:6](Sources/LLMServerModels/RemoteProviderConfig.swift#L6); `save(to:)` at [ServerConfig.swift:384–394](Sources/LLMServerModels/ServerConfig.swift#L384) writes with `.atomic` and never sets `posixPermissions` (a search for `posixPermissions` across `Sources/` returns nothing, so neither the server config nor the UI's persisted state restricts permissions). [ProvidersHandler.swift:75–85](Sources/ServerCore/ProvidersHandler.swift#L75) serializes the full provider list, keys included. Confirmed supporting facts: `trustLoopback` defaults to `true` ([ServerConfig.swift:122](Sources/LLMServerModels/ServerConfig.swift#L122), decode default [:275](Sources/LLMServerModels/ServerConfig.swift#L275)), and the token comparison in [RequestPolicy.swift](Sources/ServerCore/RequestPolicy.swift) is a plain `!=` (non-constant-time — minor on loopback, worth noting if `--expose` becomes common). The remediation is made easier by `apiKeyEnvironmentVariable` already being a first-class field, and `resolvedAPIKey()` is what the health probe uses — the env-var path is genuinely preferred today, it is just not the default in the UI.

**Independent pass: Confirmed (extended).** Same class of secret also leaves via `GET /settings` (`authToken`) and `GET /mcp/servers` (`environment` / `headers`). UI/CLI never attach Bearer, so they only work while `trustLoopback` stays true (N10). Default `allowedOrigins: ["*"]` is not an execution ACL.

**Evidence:** `RemoteProviderConfig` persists `apiKey` as a normal Codable field ([RemoteProviderConfig.swift](Sources/LLMServerModels/RemoteProviderConfig.swift#L6)), and `ServerConfig.save` serializes the whole configuration to disk at [ServerConfig.swift](Sources/LLMServerModels/ServerConfig.swift#L384). Neither configuration persistence nor UI state persistence explicitly sets restrictive POSIX permissions. The provider-management API also returns full provider records from [ProvidersHandler.swift](Sources/ServerCore/ProvidersHandler.swift#L76).

**Impact:** API keys are recoverable from the configuration file and from an authenticated or loopback-trusted `/providers` response. Default macOS permissions are environment/umask dependent; this is not a reliable secret-storage boundary. The risk is especially relevant because `trustLoopback` defaults to true, so a local process can read management data when an auth token is configured.

**Recommendation:** Prefer Keychain references for inline credentials, omit key material from management API responses, and enforce `0600` permissions plus an ownership check for the remaining configuration file. Preserve environment-variable configuration as the preferred noninteractive path.

### P2 — Inference history is an unbounded on-disk log and is fully loaded at startup

**Verification (2026-09-15): Confirmed (corrected and extended).** Correction: `shouldCompactPersistedFile: false` is at [LLMServer.swift:84–87](Sources/ServerCore/LLMServer.swift#L84), not :83 (:83 is the regular `logStore`). Whole-file load followed by `suffix(maxEntries)` at [RequestLogStore.swift:21–29](Sources/ServerCore/RequestLogStore.swift#L21); compaction gate at [:41](Sources/ServerCore/RequestLogStore.swift#L41). Extensions: (1) the inference log is **always** enabled — the CLI unconditionally passes `inference-log.jsonl` ([CLICommandRunner.swift:358–360](Sources/LLMServerPlus/CLICommandRunner.swift#L358)), so this is the default behaviour of every deployment, not an opt-in; (2) peak memory at startup is roughly **twice** the file (the full `[String]` split plus the decoded `entries` array); (3) the read side is unbounded too — `/v1/log` and `/v1/log/inference` ([RequestHandler.swift:330–338](Sources/ServerCore/RequestHandler.swift#L330), [:348–356](Sources/ServerCore/RequestHandler.swift#L348)) return **all** in-memory entries (up to 5,000) in one JSON body with no `limit`/`since` parameter. When Insights is visible, the UI fetches both every five seconds ([SettingsView.swift:1209–1214](Sources/LLMServerUI/SettingsView.swift#L1209)); it is not part of the 10-second diagnostics loop. Add pagination or a bounded tail to the read path alongside the retention policy.

**Evidence:** The regular request log compacts after twice its in-memory cap ([RequestLogStore.swift](Sources/ServerCore/RequestLogStore.swift#L41)), but `LLMServer` deliberately creates `inferenceLogStore` with `shouldCompactPersistedFile: false` at [LLMServer.swift:84–87](Sources/ServerCore/LLMServer.swift#L84). On construction, `RequestLogStore` reads the entire persisted file, splits every line into an array, and only then retains the last 5,000 entries ([RequestLogStore.swift](Sources/ServerCore/RequestLogStore.swift#L21)).

**Impact:** A long-running inference server grows `inference-log.jsonl` indefinitely. Restart time and transient memory consumption scale with all historical requests, even though only 5,000 are displayed in memory. This will eventually become an operational outage on unattended deployments.

**Recommendation:** Establish a retention policy (entry count and/or bytes), rotate archives, and tail only the required suffix at startup. If full audit history is intended, make it an explicit configurable archival feature with bounded rotation rather than the default behavior.

**Independent pass:** [API.md:833](API.md) says “most recent entries first”; `allEntries()` is oldest-first. The UI reverses ([MenuBarViewModel.swift:325](Sources/LLMServerUI/MenuBarViewModel.swift#L325)). Insights additionally polls `/log` every 5s (N15). Default log paths are shared across instances on different ports unless `LLMSERVERPLUS_CONFIG_DIR` is set; `persistAppend` has no file lock.

### P2 — Strict-concurrency and compiler warnings are present despite the project’s warning-free quality gate

**Verification (2026-09-15): Confirmed (extended).** The cited warnings reproduce on a **fresh** full build (all sources touched, `swift build --build-tests`): **35 warnings at 34 distinct locations** — 16 in `Sources` and 19 in test targets. Beyond the cited 241 / 299 / 305 / 316:

- `MLXGenerationBackend.swift`: unused `engine` [:241](Sources/Inference/MLXGenerationBackend.swift#L241) — this is not just a warning, it is N7 (BatchEngine constructed then discarded); unused `capturedGenParams` [:299](Sources/Inference/MLXGenerationBackend.swift#L299), non-Sendable `LMInput`/`any LanguageModel` [:305](Sources/Inference/MLXGenerationBackend.swift#L305), region-isolation risk [:316](Sources/Inference/MLXGenerationBackend.swift#L316), unnecessary `try` [:406](Sources/Inference/MLXGenerationBackend.swift#L406) and [:518](Sources/Inference/MLXGenerationBackend.swift#L518), unnecessary `await` [:702](Sources/Inference/MLXGenerationBackend.swift#L702).
- Twelve "result of call to `recordLookup(modelName:sessionId:cacheHint:)` is unused" warnings — [MLXGenerationBackend.swift:662](Sources/Inference/MLXGenerationBackend.swift#L662), [:1081](Sources/Inference/MLXGenerationBackend.swift#L1081), [:1099](Sources/Inference/MLXGenerationBackend.swift#L1099), plus seven in `PrefixCacheTrackerTests` and three in `CacheDiagnosticsIntegrationTests`. This is an API-design smell: `PrefixCacheTracker.recordLookup` returns a value that no caller wants and is missing `@discardableResult` (or the call sites are missing the intended use).
- `ModelDiscovery.swift`: unnecessary `try` [:258](Sources/Inference/ModelDiscovery.swift#L258) and unused `isVLM`/`isEmbedding` [:273–274](Sources/Inference/ModelDiscovery.swift#L273) — more incomplete-refactor evidence outside the Phase 32 path.
- `GenerationHelpers.swift`: unnecessary `try` [:47](Sources/Inference/GenerationHelpers.swift#L47).

**Evidence:** The successful `swift test` build emitted warnings from [MLXGenerationBackend.swift](Sources/Inference/MLXGenerationBackend.swift#L305) that non-Sendable `LMInput` and `LanguageModel` values cross isolation; the compiler also warned about region-isolation data-race risk at [line 316](Sources/Inference/MLXGenerationBackend.swift#L316). The same file contains `nonisolated(unsafe)` captures at [lines 296–299](Sources/Inference/MLXGenerationBackend.swift#L296) and [lines 393–410](Sources/Inference/MLXGenerationBackend.swift#L393), and unused locals `engine` and `capturedGenParams` at [lines 241](Sources/Inference/MLXGenerationBackend.swift#L241) and [299](Sources/Inference/MLXGenerationBackend.swift#L299).

**Impact:** The unsafe annotations make a true ownership/isolation issue easy to miss, and the project does not meet its stated “no warnings” Definition of Done. The unused values are small individually but are concrete evidence of an incomplete refactor around the Phase 32 batching/prefix-cache path.

**Recommendation:** Keep MLX objects inside their owning container/actor operation rather than returning them across isolation boundaries; encapsulate any unavoidable upstream non-Sendable boundary in a narrow, documented compatibility wrapper with a lifetime guarantee. Remove the dead locals and unnecessary `try`/`await` markers reported by the compiler.

### P3 — The UI uses a coarse, high-churn observation boundary and the main settings view is too monolithic

**Verification (2026-09-15): Confirmed (corrected).** All five `@ObservedObject var viewModel: MenuBarViewModel` sites verified — [SettingsView.swift:46](Sources/LLMServerUI/SettingsView.swift#L46), [StatusPanelView.swift:6](Sources/LLMServerUI/StatusPanelView.swift#L6), [DashboardViews.swift:5](Sources/LLMServerUI/DashboardViews.swift#L5) (`DashboardServerStatusCard`), [OnboardingView.swift:5](Sources/LLMServerUI/OnboardingView.swift#L5), [AboutView.swift:5](Sources/LLMServerUI/AboutView.swift#L5). The cited lines (45 / 5 / 4 / 4 / 4) are the `struct … : View` declarations one line above each property. `SettingsView` is 1,458 lines with `body` at [:71](Sources/LLMServerUI/SettingsView.swift#L71) and section properties from [:136](Sources/LLMServerUI/SettingsView.swift#L136). **Correction:** the diagnostics poll default is **10 seconds, not 30** ([MenuBarViewModel.swift:54](Sources/LLMServerUI/MenuBarViewModel.swift#L54), [:585](Sources/LLMServerUI/MenuBarViewModel.swift#L585), [:597](Sources/LLMServerUI/MenuBarViewModel.swift#L597), [:605](Sources/LLMServerUI/MenuBarViewModel.swift#L605)), which makes the churn argument stronger, not weaker. Additional churn source: `reloadPersistedConfig()` ([MenuBarViewModel.swift:660–668](Sources/LLMServerUI/MenuBarViewModel.swift#L660)) reassigns `config` (and possibly `editableConfig`) whenever the encoded config differs, so any background change to the file invalidates every observing screen.

**Independent pass: Confirmed (extended).** `@ObservedObject` itself is the right wrapper (the VM is owned by `MenuBarController`, not the views). Extra churn: Insights 5s log poll, menu-bar 30s `/health` poll, and `objectWillChange` forwarded into `MenuBarController` (N15). `MenuBarViewModel` is still 1,001 lines.

**Evidence:** `MenuBarViewModel` is an `@MainActor ObservableObject` ([MenuBarViewModel.swift](Sources/LLMServerUI/MenuBarViewModel.swift#L8)). Major views independently observe that one object: [SettingsView.swift:46](Sources/LLMServerUI/SettingsView.swift#L46), [StatusPanelView.swift:6](Sources/LLMServerUI/StatusPanelView.swift#L6), [DashboardViews.swift:5](Sources/LLMServerUI/DashboardViews.swift#L5), [OnboardingView.swift:5](Sources/LLMServerUI/OnboardingView.swift#L5), and [AboutView.swift:5](Sources/LLMServerUI/AboutView.swift#L5). `SettingsView` is 1,458 lines and uses many computed `some View` sections within one view, including its parent composition at [SettingsView.swift:71](Sources/LLMServerUI/SettingsView.swift#L71) and individual section properties beginning at [line 136](Sources/LLMServerUI/SettingsView.swift#L136).

**Impact:** Every `objectWillChange` broadcast causes every observing screen/section to re-evaluate, even for unrelated 10-second diagnostics polling and log changes. Computed subview properties improve organization but do not create invalidation boundaries. This is most visible in the models and insights pages, where sorting/filtering collections happens while diagnostics also update.

**Recommendation:** Migrate the shared view model to `@Observable` while retaining `@MainActor`, and pass narrow values/actions or small per-screen observable models into distinct section `View` types. This follows current SwiftUI observation guidance and makes polling updates less likely to disturb model and log rendering.

### P3 — Connection reuse is disabled for ordinary API responses

**Verification (2026-09-15): Confirmed.** `Connection: close` at [RequestHandler.swift:968](Sources/ServerCore/RequestHandler.swift#L968) and the close-on-flush at [:976–977](Sources/ServerCore/RequestHandler.swift#L976); ordinary finite responses go through this method. The MCP stream path differs as described ([MCPTransportAdapter.swift:136](Sources/ServerCore/MCPTransportAdapter.swift#L136) chunked, [:162](Sources/ServerCore/MCPTransportAdapter.swift#L162) close). Note the interaction with P2-3 and P3-1: the 10-second diagnostics poll and the five-second Insights log poll each pay a fresh TCP handshake per request; with P1-4 the ordinary per-connection config snapshot is therefore refreshed frequently, masking the stale-config problem for those clients.

**Independent pass: Confirmed (corrected).** “Every finite response” is overstated. MCP *JSON* responses use `writeSimpleJSON` ([MCPTransportAdapter.swift:96–117](Sources/ServerCore/MCPTransportAdapter.swift#L96)), which sets `Content-Length` but neither `Connection: close` nor `ctx.close`. SSE headers advertise `keep-alive` ([SSEStream.swift:20](Sources/ServerCore/SSEStream.swift#L20)) and `writeDone` does not close the channel. Result: three connection policies (ordinary JSON = close; SSE = keep-alive until the chat route closes; MCP JSON = keep-alive with a single `requestTask` slot). Combined with overwriting `requestTask` on the next `.end` ([RequestHandler.swift:201](Sources/ServerCore/RequestHandler.swift#L201)), a pipelined MCP request can drop the cancel handle for the previous one.

**Evidence:** `RequestHandler.writeResponse` unconditionally emits `Connection: close` at [RequestHandler.swift](Sources/ServerCore/RequestHandler.swift#L968) and closes the channel after each response at [lines 976–977](Sources/ServerCore/RequestHandler.swift#L976).

**Impact:** Clients cannot reuse HTTP/1.1 connections for non-streaming requests. This increases per-request latency and socket churn, especially for provider checks, dashboard polling, embedding batches, and agent loops. The special MCP adapter follows a different connection policy, which makes lifecycle behavior inconsistent.

**Recommendation:** Support normal HTTP/1.1 keep-alive for finite responses and close only when the client requests it, a parsing error occurs, or a stream completes. If forced close is a deliberate simplification, document it and test the expected throughput/connection behavior.

## Additional findings (verification pass, 2026-09-15)

These were not in the original review; all three sit in the Phase 32 session-carried-prefix-cache path, which the original pass reviewed only through the lens of its concurrency warnings (P2-4).

### N1 (P2) — Session-carried prefix caches are published before generation completes and are never refreshed afterwards

**Evidence:** [MLXGenerationBackend.swift:354–376](Sources/Inference/MLXGenerationBackend.swift#L354) creates the generation task and then immediately stores the session entry with the **live** `caches`, `state`, and `model`, using `sessionLedger = promptTokenIds` — the *prompt* prefix ([:364](Sources/Inference/MLXGenerationBackend.swift#L364)) — while the caches are still being appended to during streaming. Nothing re-stores the entry when the stream finishes: `streamRuntimeEvents` ([:535](Sources/Inference/MLXGenerationBackend.swift#L535)) only maps events, and `attachCacheCommit` ([:687](Sources/Inference/MLXGenerationBackend.swift#L687)) commits the *other* (non-carried) prefix cache. `SessionPrefixCacheStore` ([SessionPrefixCacheStore.swift:35–67](Sources/Inference/SessionPrefixCacheStore.swift#L35)) has no per-session serialization, and `SessionPrefixCacheEntry` is `@unchecked Sendable` with mutable `ledger`/`state` ([:13–19](Sources/Inference/SessionPrefixCacheStore.swift#L13)). The store doc comment states the ledger is "the previous turn's prompt plus the generated tokens", which is not what the code records.

**Impact:** (a) a client that abandons or cancels a stream leaves the caches advanced past the recorded ledger, and the next request matching that prefix silently generates on partially-consumed caches — wrong output, with no error and no diagnostic; (b) with `maxConcurrentInferenceSlots > 1` (supported; default 1 — [ServerConfig.swift:131](Sources/LLMServerModels/ServerConfig.swift#L131)), two requests for the same `sessionId` can generate against the same mutable `KVCache` objects concurrently; (c) the retained `any LanguageModel` per entry also keeps model weights alive past unload. This is a correctness/lifetime defect, not unbounded growth — capacity *is* bounded ([MLXGenerationBackend.swift:31–33](Sources/Inference/MLXGenerationBackend.swift#L31)).

**Independent pass: Confirmed (extended).** Three more defects on the same path:

1. **Empty `sessionId` is a real key.** Lookup/store use `parameters.sessionId ?? ""` ([MLXGenerationBackend.swift:323](Sources/Inference/MLXGenerationBackend.swift#L323), [:369](Sources/Inference/MLXGenerationBackend.swift#L369)). Requests that never opted into sessions share one anonymous slot per `(model, hint)`.
2. **The other half of the key is a per-turn prompt hash.** `resolveGenerationParameters` fills `cacheHint` from up to 512 current prompt tokens ([MLXGenerationBackend.swift:948–976](Sources/Inference/MLXGenerationBackend.swift#L948), [PrefixCacheKeyBuilder.swift](Sources/LLMServerModels/PrefixCacheKeyBuilder.swift)). Turn 2 usually changes the hash → lookup miss (matches the Phase 32 measurement that carried cache does not skip re-prefill). A long system prompt that saturates the 512-token window can keep the hint stable and then *hit* with the misaligned live KV from (a).
3. **Unload/idle eviction never clears the store.** `evictIfIdle` drops `modelCache` / `batchEngines` / `mtpDrafters` ([MLXGenerationBackend.swift:846–863](Sources/Inference/MLXGenerationBackend.swift#L846)) but never calls `sessionPrefixCacheStore.removeAll()` (the only clearer, [SessionPrefixCacheStore.swift:70](Sources/Inference/SessionPrefixCacheStore.swift#L70)). Entries retain `LanguageModel` + GPU KV after the model is notionally unloaded.

Additionally, `runGeneration` pins `activeGenerations` with `defer { markGenerationFinished }` ([MLXGenerationBackend.swift:647–648](Sources/Inference/MLXGenerationBackend.swift#L647)) and then **returns the stream** — the defer runs when the inner tasks are created, not when decode ends. Default idle timeout is 600s ([ServerConfig.swift:129](Sources/LLMServerModels/ServerConfig.swift#L129)), so eviction can race an in-flight TokenIterator. This is part of N1, not N15.

**Recommendation:** Publish/refresh a session entry only at a defined terminal point (completion, cancellation, or error); record the true post-generation ledger; skip empty `sessionId`; do not key reuse by a per-turn prompt hash; invalidate (not reuse) the entry when a stream is cancelled; serialize access per session; clear the store on unload/evict; pin `activeGenerations` until the outer generate task finishes.

**Missing coverage:** No test covers cancellation between the store call and stream completion, nor two concurrent same-session generations.

### N2 (P3) — Dead carried-cache consumer that would clobber the live entry

**Evidence:** `MLXGenerationBackend.consumeCarriedGeneration` ([:483–533](Sources/Inference/MLXGenerationBackend.swift#L483)) is `private static` and has **zero callers** in `Sources/` or `Tests/` (grep). Its terminal store ([:520–525](Sources/Inference/MLXGenerationBackend.swift#L520)) writes an entry with `caches: []`, `state: nil`, `model: nil`, and it discards its task with `_ = task` ([:531](Sources/Inference/MLXGenerationBackend.swift#L531)).

**Impact:** The dead code is currently harmless, but it is the only place implementing the ledger-extension logic N1 says the live path is missing (tokenizer re-encode at [:514–519](Sources/Inference/MLXGenerationBackend.swift#L514)), so it misleads maintainers. If wired up as written it would replace live caches with an empty array; `SessionPrefixCacheStore.lookup` rejects only *empty ledgers*, so a later request would match and generate with no KV cache at all.

**Recommendation:** Delete it, or complete and wire it in as the carried path's post-completion commit with a real cache/state payload and an owned task. Do not leave it in place.

### N3 (P2) — Unowned tasks in the generation path

**Final pass: severity raised P3 → P2.** The original write-up labelled this P3; the producer leak plus remote billing is a reliability defect, not a tidy-up.

**Evidence:** `streamRuntimeEvents` starts a bare `Task {}` ([:539](Sources/Inference/MLXGenerationBackend.swift#L539)) whose lifetime is not tied to the returned stream, and `generateWithBatchEngine` discards the generation task with `_ = generationTask` ([:361](Sources/Inference/MLXGenerationBackend.swift#L361)). The neighbouring `attachCacheCommit` ([:687–712](Sources/Inference/MLXGenerationBackend.swift#L687)) does the right thing: it installs `continuation.onTermination = { task.cancel() }`. Outer `generate()` *does* install `onTermination` ([:630](Sources/Inference/MLXGenerationBackend.swift#L630)), and `GenerationSessionManager.startGeneration` removes the scheduler slot in `cleanupGeneration` after the outer stream ends or is cancelled ([:336–367](Sources/Inference/GenerationSessionManager.swift#L336)).

**Impact:** Client disconnect **does** free the `GenerationSessionManager` slot (the original “holds an inference slot” claim is overstated). What continues is the inner MLX `generateTask` / `streamRuntimeEvents` loop, which keeps mutating the session KV published in N1, and — on the remote path — the URLSession byte stream.

**Recommendation:** Apply the `onTermination`/`withTaskGroup` pattern from `attachCacheCommit` and the OpenAI/Anthropic handlers to every task that produces a stream, and remove the `_ =` discards. Cancel must reach `generationTask`, not only the mapping task.

**Independent pass: Confirmed (extended).** The same unowned-`Task` pattern is the default in the provider stack: [HTTPTransport.swift:12](Sources/Providers/HTTPTransport.swift#L12) (URLSession `AsyncBytes` with no `onTermination`), [OpenAIProvider.swift:118](Sources/Providers/OpenAIProvider.swift#L118)/[:143](Sources/Providers/OpenAIProvider.swift#L143), [AnthropicProvider.swift:104](Sources/Providers/AnthropicProvider.swift#L104)/[:170](Sources/Providers/AnthropicProvider.swift#L170), [GeminiProvider.swift:108](Sources/Providers/GeminiProvider.swift#L108)/[:188](Sources/Providers/GeminiProvider.swift#L188). Client abort of a remote stream keeps billing the upstream until the 120s request timeout. OpenAI SSE keep-alive is also not cancelled on `CancellationError` ([OpenAIHandler.swift:226–228](Sources/ServerCore/OpenAIHandler.swift#L226)).

## Additional findings (independent full-tree pass, 2026-09-15)

These sit outside the original ten findings and N1–N3. All were checked against the current tree; none were introduced by uncommitted source changes (there are none).

### N4 (P1) — `POST /v1/reload` is not equivalent to SIGHUP and can overwrite disk

**Evidence:** [API.md:832](API.md) documents `POST /reload` as “Reload config (equivalent to SIGHUP)”. SIGHUP actually loads from disk and calls `applyReload` ([CLICommandRunner.swift:113–161](Sources/LLMServerPlus/CLICommandRunner.swift#L113)). HTTP reload feeds the **per-connection snapshot** into `applyConfig` ([RequestHandler.swift:371–374](Sources/ServerCore/RequestHandler.swift#L371), [LifecycleHandler.swift:22–24](Sources/ServerCore/LifecycleHandler.swift#L22)), which **persists** that snapshot ([LLMServer.swift:176–178](Sources/ServerCore/LLMServer.swift#L176)). Persist errors are swallowed (`try?` in `safeMutator`, [RequestHandler.swift:52–56](Sources/ServerCore/RequestHandler.swift#L52)). The CLI `reload` command POSTs `/v1/reload` ([CLICommandRunner.swift:470–477](Sources/LLMServerPlus/CLICommandRunner.swift#L470)).

**Impact:** Two distinct failure modes, both silent:

1. **Common path (CLI / curl, `Connection: close`).** A new connection snapshots *current live* config and `applyConfig` persists it. Edits made to `config.json` that the process never loaded are overwritten. This is the opposite of SIGHUP.
2. **Long-lived path (MCP JSON keep-alive / SSE).** The connection’s *stale* snapshot is persisted and can revert settings applied on another connection, still returning `{"status":"reloaded"}`.

Persist errors are swallowed (`try?` in `safeMutator`), so both paths can report success after a failed write.

**Recommendation:** HTTP reload should use `diskLoader` (already injected into `SettingsHandler`) and share the SIGHUP path (`loadConfig` + `applyReload`). Do not persist a connection snapshot. Surface persist failures as 500.

**Missing coverage:** `LifecycleHandlerTests` only assert the JSON body.

### N5 (P2) — Shutdown `exit(0)` runs before the documented response

**Evidence:** [LifecycleHandler.swift:17–19](Sources/ServerCore/LifecycleHandler.swift#L17) awaits `shutdownClosure()` then would return `{"status":"shutting_down"}`. The closure is `stop(); exit(0)` ([LLMServer.swift:235–238](Sources/ServerCore/LLMServer.swift#L235)). [API.md:154](API.md) states “The process terminates after the response is sent.” `llmserverplus stop` treats a non-2xx as “Server is not running.” ([CLICommandRunner.swift:460–467](Sources/LLMServerPlus/CLICommandRunner.swift#L460), [:493–501](Sources/LLMServerPlus/CLICommandRunner.swift#L493)).

**Impact:** Clients never receive the documented 200. The CLI prints the wrong status on a successful stop. `stop()` also closes the requesting channel first.

**Recommendation:** Write and flush the 200, then stop/exit from a detached shutdown task. Teach the CLI to treat connection-reset after POST `/shutdown` as success.

### N6 (P2) — MCP proxy constructs a new SDK `Server` per HTTP request

**Evidence:** Covered in the P2-1 correction. `handleProxyRequest` also overwrites `Accept` to `application/json` ([MCPService.swift:283–285](Sources/Inference/MCPService.swift#L283)), which disables Streamable-HTTP SSE negotiation. `stopProxyServer` only disconnects **outbound** MCP clients ([MCPService.swift:189–192](Sources/Inference/MCPService.swift#L189)). The integration-test fixture demonstrates the intended lifecycle: create the `Server` and transport once in `startProxyServer`, retain them, then cancel the task and call `server.stop()` in `stopProxyServer` ([MCPProxyIntegrationTests.swift:587–685](Tests/IntegrationTests/MCPProxyIntegrationTests.swift#L587)). The production implementation does none of that retention.

**Impact:** Every `/mcp` request creates a distinct SDK server and an unowned `waitUntilCompleted()` task with no explicit completion path. That is unnecessary allocation and can retain tasks for the server/transport lifetime; streaming disconnects also leave the adapter task from P2-1 running. A lifecycle test should prove that a completed or disconnected proxy request releases both tasks.

**Recommendation:** One long-lived `Server`+transport owned by `MCPServiceManager`, started from a real `startProxyServer()`, stopped from `stopProxyServer()`, with request forwarding on a structured task bound to the NIO channel.

### N7 (P2) — DFlash v1 / DDTree are documented as BatchEngine path; the engine is discarded

**Evidence:** [MLXGenerationBackend.swift:162–164](Sources/Inference/MLXGenerationBackend.swift#L162) says “plain AR and the block-diffusion strategies (DFlash/DDTree) ride the BatchEngine”. `generateWithBatchEngine` always calls `getOrCreateBatchEngine` ([MLXGenerationBackend.swift:241](Sources/Inference/MLXGenerationBackend.swift#L241)) then ignores the result and builds a plain `TokenIterator` + `generateTask` ([:346–360](Sources/Inference/MLXGenerationBackend.swift#L346)). `routesToDirectGeneration` sends only `.mtp`, `.dflash2`, and thinking budgets to `generateDirect` ([:217–227](Sources/Inference/MLXGenerationBackend.swift#L217)). `generateDirect` *does* contain the dispatching generate overload that constructs `SpecDecStrategyTokenIterator`, with an explicit comment that the default TokenIterator “would silently ignore the draft strategy” ([:442–447](Sources/Inference/MLXGenerationBackend.swift#L442)) — but DFlash v1 / DDTree never reach that branch.

**Impact:** `speculativeDecodingProfile: dflash|ddtree` and request `draft_strategy` of those names fall through to autoregressive decode. MTP / DFlash2 / thinking also skip the session-carried cache entirely (`generateDirect` never talks to `sessionPrefixCacheStore`).

**Final pass:** `lastAppliedDraftStrategy` ([:273](Sources/Inference/MLXGenerationBackend.swift#L273)) is compiled only in `DEBUG` / `ENABLE_TESTING`. Production `/diagnostics/runtime` reports `speculativeActive` / `activeDraftStrategy` from `SpeculativeDecodingResolver` via `speculativeDiagnostics.update(resolution)` *before* generation ([MLXService.swift:275](Sources/Inference/MLXService.swift#L275), [:448–464](Sources/Inference/MLXService.swift#L448)). That still means the dashboard can show a strategy as active that `TokenIterator` never executed; it is not the test-only field doing it.

**Recommendation:** Either call `engine.generate` for block diffusion, or route DFlash/DDTree through the `generateDirect` overload that already handles `usesBlockDiffusion`. Stop creating an unused BatchEngine on the direct path. Do not mark a strategy active in diagnostics unless the iterator actually consumed it.

**Missing coverage:** `MLXGenerationBackendTests` asserts routing booleans, not that `BatchEngine.generate` / `SpecDecStrategyTokenIterator` is invoked.

### N8 (P2) — OpenAI-compatible streaming tool-call deltas cannot decode; SSE errors are swallowed

**Evidence:** `OpenAIModels.ToolCall` / `FunctionCall` require `id`, `type`, `name`, `arguments` ([OpenAIModels.swift:356–373](Sources/LLMServerModels/OpenAIModels.swift#L356)). Upstream incremental deltas omit those fields. Decode is `try?` ([OpenAIProvider.swift:126–128](Sources/Providers/OpenAIProvider.swift#L126)), so fragments are dropped. The same `try?` swallows `{error:…}` SSE payloads in OpenAI, Anthropic, and Gemini stream loops.

**Impact:** Non-stream remote tools work; streaming tool calls on OpenAI-compatible remotes silently vanish. Error events finish as truncated success.

**Recommendation:** A stream-specific delta DTO with optional `id`/`name`/`index`; accumulate arguments; fail closed on error payloads.

### N9 (P2) — Provider health, type, and embeddings disagree with inference

**Evidence:**

- Probe always sends `Authorization: Bearer` and treats `status < 500` as reachable ([ProvidersHandler.swift:33–35](Sources/ServerCore/ProvidersHandler.swift#L33), [:64](Sources/ServerCore/ProvidersHandler.swift#L64)). Anthropic inference uses `x-api-key`; Gemini uses `?key=`. A 401 is “healthy”.
- Provider protocol is inferred from `config.name` exactly matching `"openai"`/`"gemini"`/`"anthropic"` ([ProviderFactory.swift:34–38](Sources/LLMServerPlus/ProviderFactory.swift#L34)); anything else is OpenAI-compatible. There is no `type` field on `RemoteProviderConfig`.
- `ProviderAdapter.createEmbeddings` throws `NSError` 501 ([ModelServiceRouter.swift:175–180](Sources/ServerCore/ModelServiceRouter.swift#L175)). `openai/text-embedding-3-small` is not proxied.
- `ModelServiceRouter` implements only the no-priority chat overloads ([ModelServiceRouter.swift:37–56](Sources/ServerCore/ModelServiceRouter.swift#L37)); the protocol default then strips priority ([ModelService.swift:52–64](Sources/LLMServerModels/ModelService.swift#L52)). Enabling any remote provider silently disables high/low priority for **local** MLX as well.
- Gemini outbound maps every non-assistant role to `"user"` and never sets `systemInstruction` ([GeminiFormatMapper.swift:16](Sources/Providers/GeminiFormatMapper.swift#L16), [GeminiProvider.swift:61](Sources/Providers/GeminiProvider.swift#L61)), despite `GenerateContentRequest.systemInstruction` existing ([GeminiModels.swift:6](Sources/LLMServerModels/GeminiModels.swift#L6)). Consecutive system+user turns become consecutive `user` turns.

**Recommendation:** Per-protocol probes (2xx only); an explicit `type` on `RemoteProviderConfig`; pass `priority:` through the router; either proxy embeddings or return a documented 400; map OpenAI `system` to Gemini `systemInstruction`.

### N10 (P2) — Management APIs and the UI leak or depend on loopback trust

**Evidence:**

- `GET /settings` returns `authToken` ([SettingsDTO.swift:6](Sources/LLMServerModels/SettingsDTO.swift#L6), [SettingsHandler.swift:20–29](Sources/ServerCore/SettingsHandler.swift#L20)).
- `GET /mcp/servers` returns `environment` and `headers` ([MCPServersHandler.swift:21–29](Sources/ServerCore/MCPServersHandler.swift#L21)).
- Defaults are `authToken = nil`, `trustLoopback = true`, `allowedOrigins = ["*"]` ([ServerConfig.swift:121–123](Sources/LLMServerModels/ServerConfig.swift#L121)). CORS is not an ACL: disallowed origins still execute the handler ([RequestPolicy.swift:14–28](Sources/ServerCore/RequestPolicy.swift#L14), [RequestHandler.swift:136–157](Sources/ServerCore/RequestHandler.swift#L136)).
- UI and CLI management HTTP never send `Authorization` (grep of `Sources/LLMServerUI` / `LLMServerPlusUI` / `LLMServerCLI` / `LLMServerPlus` for `Bearer` is empty aside from the settings hint). They rely on `trustLoopback`. Setting `trustLoopback: false` breaks Settings, diagnostics, unload, and `llmserverplus stop`.

**Impact:** Extends P2-2 rather than replacing it. Loopback processes can read the auth token and MCP headers; `--expose` without a token plus CORS `*` is a browser-reachable management surface (CORS does not stop the handler from running). Disabling loopback trust without teaching the UI to send Bearer is a footgun.

**Recommendation:** Redact secrets on GET; send Bearer from UI/CLI; do not default CORS to `*`; treat `Origin` as ACL for state-changing routes when `trustLoopback` is on.

### N11 (P2) — UI `editableConfig` is not updated on provider mutations; Save can drop keys

**Evidence:** `upsertProvider` / `removeProvider` / `moveProvider` assign `config` only ([MenuBarViewModel.swift:416–447](Sources/LLMServerUI/MenuBarViewModel.swift#L416)). MCP upsert **does** patch `editableConfig` ([:501](Sources/LLMServerUI/MenuBarViewModel.swift#L501), [:512](Sources/LLMServerUI/MenuBarViewModel.swift#L512)). `saveSettings()` persists `editableConfig` ([:374–389](Sources/LLMServerUI/MenuBarViewModel.swift#L374)). After a successful start the UI unconditionally `saveSettings()` ([MenuBarController.swift:166–168](Sources/LLMServerPlusUI/MenuBarController.swift#L166)). `applyMutation` writes disk first, then `try?` the HTTP mutator ([MenuBarViewModel.swift:671–679](Sources/LLMServerUI/MenuBarViewModel.swift#L671)); tests treat “disk updated even when mutator throws” as desired.

**Impact:** Add provider → Start or “Save Settings” can write the stale provider list to disk and PUT `/settings`, dropping API keys. CLI `provider add` / `mcp add-*` also write disk only and never reload a running server.

**Recommendation:** After every mutation, update `editableConfig` the way MCP already does. Do not `saveSettings()` after start. Fail visibly on mutator errors. CLI writes should POST `/reload` (once N4 is fixed) if a server is up.

### N12 (P2) — UI stop/cancel does not own every server it can see

**Evidence:** `stopServerFromUI` only `runtime.stop()`s the spawned handle ([MenuBarController.swift:183–190](Sources/LLMServerPlusUI/MenuBarController.swift#L183)). A CLI-started server on the same port shows green via `/health` but Stop is a no-op. Cancel after `launchDetachedServer` returns drops the handle without `stop()` ([:144–174](Sources/LLMServerPlusUI/MenuBarController.swift#L144)). Unexpected-exit restart has no backoff cap ([:150–162](Sources/LLMServerPlusUI/MenuBarController.swift#L150)). `ServerLaunchCommandBuilder` passes only `--port`, `--models-dir`, and optionally `--expose` ([ServerLaunchCommandBuilder.swift:4–10](Sources/LLMServerCLI/ServerLaunchCommandBuilder.swift#L4)); CLI `serve` also has `--max-concurrent-slots`, `--max-queue-depth`, `--wired-limit`.

**Impact:** Orphan `llmserverplus` processes (wired memory, GPU); restart storms; UI cannot express CLI resource limits except by hoping disk matches.

**Recommendation:** Stop via `POST /v1/shutdown` whenever the endpoint is reachable, not only the spawned handle; always `stop()` a handle on cancel; cap restarts; pass the remaining `serve` flags from config.

### N13 (P3) — `API.md` / CLI / log-order drift

**Evidence:**

- `POST /embeddings` is routed ([Router.swift:88–89](Sources/ServerCore/Router.swift#L88), [RequestHandler.swift:434](Sources/ServerCore/RequestHandler.swift#L434)) and tested, but absent from `API.md`.
- CLI `mcp-bridge`, `serve --max-concurrent-slots`, and `--max-queue-depth` are parsed **and listed in CLI help** ([CLI.swift:238–246](Sources/LLMServerCLI/CLI.swift#L238)) but omitted from [API.md:9–37](API.md). The drift is the API document, not the binary’s help text.
- `GET /log` is documented as “most recent entries first” ([API.md:833](API.md)); `RequestLogStore.allEntries()` is oldest-first ([RequestLogStore.swift:47–48](Sources/ServerCore/RequestLogStore.swift#L47)). The UI reverses client-side ([MenuBarViewModel.swift:325](Sources/LLMServerUI/MenuBarViewModel.swift#L325)).
- `Package.swift` requires macOS 26 / Swift 6.2; `.github/workflows/ci.yml` uses `macos-15` + `Xcode_16`. `project.yml` sets both `deploymentTarget.macOS: "15.0"` and per-target `MACOSX_DEPLOYMENT_TARGET: "26.0"`, and the Xcode UI target depends on `Providers` while the SPM executable does not.

**Recommendation:** Document embeddings and the missing CLI flags; reverse in the store or fix the doc; make CI’s image match the package; drop the unused Xcode `Providers` edge.

### N14 (P3) — Stub surfaces that look like features

**Evidence:** `distributedInferenceDiagnostics` hardcodes `executionReady = false` and `effectiveMode` of `"evaluation-only"` ([MLXService.swift:484–505](Sources/Inference/MLXService.swift#L484)). `GenerationBackendIdentifier.foundationModels` / `.coreAI` and `ModelCapabilities.foundationModelsEligible` / `coreAIEligible` are never set true (`Package.swift` `traits: []`). `GenerationSessionManager.loadModel` / `unloadModel(name:)` are `periphery:ignore` wrappers with no production callers.

**Impact:** `GET /settings` and `ServerConfig` round-trip distributed-inference and Foundation Models fields that cannot execute. The macOS Settings UI does **not** surface distributed-inference controls (no matches under `Sources/LLMServerUI`). Not dead files — live stubs on the HTTP/config surface. Fine if labelled; misleading if a client treats `executionReady` or `foundation_models_eligible` as shipped capability.

**Recommendation:** Keep the DTOs; mark evaluation-only in `API.md` and any client that renders `SettingsDTO`; delete the unused session-manager wrappers and the empty `startProxyServer` body once N6 lands.

### N15 (P3) — Extra UI polling and observation churn beyond the 10s diagnostics loop

**Evidence:** Insights tab runs a **5-second** `fetchLog` loop ([SettingsView.swift:1209–1214](Sources/LLMServerUI/SettingsView.swift#L1209)) on top of the 10s diagnostics poll and the 30s menu-bar `/health` poll ([MenuBarController.swift:67–83](Sources/LLMServerPlusUI/MenuBarController.swift#L67)). `MenuBarController` forwards every `viewModel.objectWillChange` ([:63–65](Sources/LLMServerPlusUI/MenuBarController.swift#L63)), so the `MenuBarExtra` label re-renders on log ticks. Combined with unbounded `/v1/log` (P2-3) this is a 5s full-log serialize while Insights is open.

**Recommendation:** One polling coordinator; page the log API (remediation item 7); don’t forward the entire VM `objectWillChange` into the menu-bar controller.

## Redundant / poorly developed areas

- The remote-request adaptation is duplicated across `ProviderAdapter`, `OpenAIProvider`, and `GeminiProvider`; each reconstructs a slightly different subset of `ChatCompletionRequest`. This duplication is the direct cause of the parameter-loss finding. Use one explicit request transformation per provider protocol. **Independent pass:** Anthropic is a fourth reconstruction (`openAIRequestToAnthropic` drops `tools`/`toolChoice` even though inbound Anthropic→OpenAI maps them). `GeminiProvider` rebuilds the same `GenerateContentRequest` three times. `ProviderService.streamNormalizedEvents` default drops reasoning *and* tools — a trap for the next provider. There is no `type` field; protocol is inferred from `name`.
- The UI’s `MenuBarViewModel` combines transport, persistence, diagnostics polling, model scanning, provider/MCP mutation, log retrieval, and all screen state in a 1,001-line type. Its test suite is correspondingly fragmented across many mutation and integration tests. Split transport/persistence services from screen-focused observable state before adding more settings features. **Independent pass:** four config copies (disk, `config`, `editableConfig`, live server) with MCP keeping `editableConfig` in sync and providers not (N11). Three independent poll loops (5s Insights, 10s diagnostics, 30s menu-bar health). UI launch argv is a subset of CLI `serve`. HTTP clients are copy-pasted closures, none of which send Bearer.
- The current Periphery configuration points at a pre-existing `.build-xcode` index. The scan reported declaration conflicts and then flagged a broad set of actively routed code as unused, so it cannot currently serve as trustworthy dead-code evidence. Regenerate/isolate the index in CI and fail only on a clean scan. **Verified 2026-09-15:** `periphery scan --format xcode` emits `Declaration conflict detected … has already been indexed` for `ProviderDiagnostic.name`/`MCPServerDiagnostic.name` (`Sources/LLMServerUI/RuntimeDiagnostics.swift`) and then reports ~422 unused declarations, including `SettingsHandler.handlePut(body:)` and `handlePatch(body:)` — both of which are routed from [RequestHandler.swift:706](Sources/ServerCore/RequestHandler.swift#L706) and [:711](Sources/ServerCore/RequestHandler.swift#L711). The claim holds: the scan is not usable as dead-code evidence until the index is regenerated in isolation. Ironically, the one piece of genuinely dead code this pass found (N2) is *not* something Periphery surfaced. **Independent pass:** also missed empty `startProxyServer()`, `GenerationSessionManager.loadModel`/`unloadModel(name:)`, and the unused `isVLM`/`isEmbedding` locals. CI runs `periphery scan` without `Scripts/xcode-mlx.sh build` (`.github/workflows/ci.yml`); Makefile `dead-code` *does* build first. `.swiftlint.yml` lists `force_unwrapping` in both `disabled_rules` and `opt_in_rules`, so provider `URL(string:)!` is not gated.
- **New 2026-09-15:** The Phase 32 carried-cache path carries its own redundancy — `consumeCarriedGeneration` is unreachable (N2) while `attachCacheCommit` and the inline store at [MLXGenerationBackend.swift:366](Sources/Inference/MLXGenerationBackend.swift#L366) implement two different, unreconciled notions of "commit the session cache". Consolidate on one before building further on this path. **Independent pass:** a third unreconciled path is `generateDirect`, which never reads or writes `sessionPrefixCacheStore`. Prefix-cache *stats* (`PrefixCacheTracker`) also disagree with the session store: `recordLookup` treats any previously committed `(model, sessionId)` as a hit without checking the ledger/hint.
- **Independent pass — lifecycle duplication:** SIGHUP rebuilds `MLXService` with a ~20-parameter list ([CLICommandRunner.swift:128–150](Sources/LLMServerPlus/CLICommandRunner.swift#L128)); `startEmbeddedServer` repeats it ([:209–231](Sources/LLMServerPlus/CLICommandRunner.swift#L209)). HTTP `/reload` does neither — it snapshots the connection and `applyConfig`s. Three “reload” behaviors for one documented operation (N4).
- **Independent pass — error JSON helpers:** four private `errorJSON` functions (`OpenAIHandler`, `AnthropicHandler`, `GeminiHandler`, `MCPHandler`) with slightly different envelopes. Fine per protocol; still copy-paste.
- **Independent pass — not dead:** `NullMCPService`, every `Router.Route` case, `DistributedInferenceModels.swift` (stub but routed), Foundation Models *fields* (API surface). Do not delete from a Periphery report.

## Validation performed

### Original pass

- Reviewed all source/test targets listed by `Package.swift`, the public API document, package/project configuration, and CI/dead-code tooling configuration.
- `swiftlint --strict`: passed with **0 violations**.
- `swiftformat --lint .`: passed with **0 files requiring formatting**.
- `swift test`: completed successfully; build emitted the compiler warnings described above.
- `periphery scan --format xcode`: completed with index declaration-conflict warnings and extensive false-positive-looking unused reports; it is not reliable until the index-store setup is corrected.

### Verification pass (2026-09-15), HEAD `6883a3c`

- Re-read every cited evidence site against the current tree and re-ran each claim that is checkable by search (absence of a body-size cap, absence of `posixPermissions`, absence of penalty/logprob/tool coverage in provider tests, absence of callers for `consumeCarriedGeneration`).
- `swift test`: **passed, 0 failures.** Six test targets: 126 + 299 + 63 + 187 + 103 + 315 = **1,093 tests across the reported suites** (live MLX suites gated out).
- `swiftlint --strict`: **0 violations / 0 serious** across 243 files — reconfirmed.
- `swiftformat --lint .`: **0/244 files require formatting** (35 skipped) — reconfirmed.
- `swift build --build-tests` after touching every source file (so nothing came from the build cache): **35 warnings at 34 distinct locations** — `MLXGenerationBackend.swift` 12, `ModelDiscovery.swift` 3, `GenerationHelpers.swift` 1, and 19 in test targets (`PrefixCacheTrackerTests` 7, `DFlash2DrafterSelectionTests` 5, `CacheDiagnosticsIntegrationTests` 3, `MLXGenerationBackendTests` 2, `DFlashV1DDTreeLiveValidationTests` 2). Plus one unrelated `missing creator for mutated node` notice from the vendored `mlx-swift_Cmlx.bundle`. This is the number the "no warnings" Definition of Done is currently missing by.
- `periphery scan --format xcode`: 422 warnings including index declaration conflicts — reconfirmed as unusable (see above).
- Not re-run: `Scripts/xcode-mlx.sh test` (live MLX gates). No change in this pass touches local inference behaviour, but N1/N2/N3 sit in that path and should be validated with the live gates before and after any fix.

### Independent full-tree pass (2026-09-15), same HEAD `6883a3c`

- Re-read ServerCore, Inference, Providers, UI/CLI, DTOs, `API.md`, `Package.swift`, `project.yml`, `.periphery.yml`, and `.github/workflows/ci.yml`. Cross-checked every new citation above (reload vs SIGHUP, empty `startProxyServer`, `sessionId ?? ""`, unused BatchEngine vs `usesBlockDiffusion` comment, ToolCall required fields, `editableConfig` provider vs MCP split, UI Bearer absence, CI image vs package platform).
- Confirmed by search: no `posixPermissions` in `Sources/`; no `Authorization`/`Bearer` construction in UI/CLI management clients; `consumeCarriedGeneration` still has zero callers; `sessionPrefixCacheStore.removeAll` is never called from unload/evict.
- Quality gates were **not** re-run this pass (identical tree to the verification pass aside from this document). Live MLX gates still not re-run; N1/N7 need `Scripts/xcode-mlx.sh test` before and after any fix. (N15 is UI polling and does not need the live MLX gate.)
- CI as written (`macos-15` + `Xcode_16`) cannot match `Package.swift`'s macOS 26 / Swift 6.2 requirement; treat that as a separate operational finding (N13), not as a reason the local gates are invalid.

### Final pass (2026-09-15), same HEAD `6883a3c`

- Re-read this document end-to-end and re-checked the citations that the independent pass had left shaky: N1→N15 cross-ref, `GenerationSessionManager` slot cleanup vs N3, `lastAppliedDraftStrategy` compile guards, Settings UI `distributed` grep (zero hits), CLI help vs `API.md` command table, `MCPProxyIntegrationTests` fixture lifecycle, `API.md:154` shutdown wording, `applyConfig` persist-after-assign.
- No new product findings. Several severities/claims were narrowed (N3 slot leak, N7 test-only field, N14 UI knobs, N4 common vs long-lived reload path).
- Still not re-run: `swift test`, `swiftlint`, `swiftformat`, `periphery`, `Scripts/xcode-mlx.sh test`.

## Suggested remediation order

1. Add bounded request-body handling and remove provider URL force unwraps (hoist `ProvidersHandler.probeRequest`'s existing validation). Align probes with real auth/paths and 2xx-only (N9).
2. Make remote request forwarding lossless/explicit and add provider contract tests — including `tools`/`toolChoice`, which Anthropic and Gemini drop today. Single `upstreamRequest` helper; stream `DeltaToolCall`; Gemini `systemInstruction` (N8, N9).
3. Replace the unsynchronized live-config bridge with a safe snapshot/lifetime design. Make HTTP `/reload` share the SIGHUP path and **not** persist a connection snapshot (N4). Write shutdown 200 before `exit` (N5).
4. Tie MCP stream forwarding to request cancellation **and** replace the per-request SDK `Server` with one long-lived proxy (N6; this retracts the old “accepted exception”). Set a credential/retention policy; redact `apiKey`/`authToken`/MCP headers on GET; send Bearer from UI/CLI (N10).
5. Resolve strict-concurrency compiler warnings, then clean up the UI observation boundary and Periphery index pipeline. Sync `editableConfig` on provider mutations and stop post-start `saveSettings()` (N11). Stop/cancel must reap processes (N12).
6. **(new)** Fix the carried-prefix-cache lifecycle before it gains more users: terminal-only publish, real post-generation ledger, skip empty `sessionId`, do not key reuse by a per-turn hint, invalidate on cancel, per-session serialization, clear store on unload, pin `activeGenerations` until decode ends (N1); remove the dead `consumeCarriedGeneration` (N2); give stream-producing tasks owned lifetimes including `HTTPTransport` and provider streams (N3). Gate with `Scripts/xcode-mlx.sh test`.
7. **(new)** Bound the log read path (`/v1/log`, `/v1/log/inference` pagination) at the same time as the on-disk retention policy, so the five-second Insights poll (N15) stops serializing 5,000 entries per request. Fix log order in the API or the store (N13).
8. **(new)** Restore or explicitly disable DFlash v1 / DDTree: stop discarding `BatchEngine`, or route those strategies through the `usesBlockDiffusion` generate overload (N7). Pass `priority:` through `ModelServiceRouter`. Document `/embeddings` or return a structured 400 for remote embedding ids (N9, N13).
9. **(new)** Tooling: regenerate Periphery against an isolated index in CI that actually builds; align CI’s Xcode/macOS image with `Package.swift`; drop the unused Xcode `Providers` dependency; resolve the `force_unwrapping` SwiftLint contradiction.
