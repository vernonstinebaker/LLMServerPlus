# LLMServerPlus Improvement Plan

> Derived from verified findings in `AUDIT.md` and `OPTOMIZE.md`.  
> **DO NOT begin any phase without explicit approval.**  
> Each phase must leave `swift build` clean and `swift test` green before the next phase starts.

---

## Phase 1 — Correctness & Error Visibility (High Priority)

These items have direct correctness, crash, or deadlock consequences.

### 1.1 Replace `DispatchSemaphore` with async/await and fix CLI status probing (AUDIT §7.10)
- **File:** `Sources/LLMServerPlus/CLICommandRunner.swift`
- **Change:** Replace `DispatchSemaphore.wait()` in `postManagementEndpoint` with `await URLSession.data(for:)`.
- **Also change:** Split the current helper into method-aware request helpers so `showStatus()` probes `/health` with `GET`, while `stopServer()` and `reloadServer()` continue using `POST`.
- **Callers to update:** `showStatus()`, `stopServer()`, `reloadServer()` become async and are awaited from `run()`.
- **Why:** Blocking a Swift Concurrency cooperative thread with a semaphore is a latent deadlock.
- **Why:** The current shared helper also sends `POST /health`, which is incorrect for the routed health endpoint.

### 1.2 Replace `KVCacheStore` force-unwrap (AUDIT §7.8)
- **File:** `Sources/Inference/KVCacheStore.swift`
- **Change:** Replace the `FileManager.default.urls(...).first!` force-unwrap in `defaultCacheDirectory()` with a safe fallback strategy.
- **Preferred fix:** Fall back to `FileManager.default.temporaryDirectory/appendingPathComponent("llmserverplus/kv")` so callers do not have to become throwing.
- **Why:** Crash risk if the system cache directory lookup unexpectedly returns no result.

### 1.3 Replace `KVCacheStore.deepCopyCache` assertion (AUDIT §7.9)
- **File:** `Sources/Inference/KVCacheStore.swift`
- **Change:** Replace `assertionFailure` with a thrown typed error.
- **Implementation detail:** Make `deepCopyCache(_:)` throwing and update call sites to invalidate the offending cache and recover instead of silently manufacturing a fallback cache.
- **Why:** Release builds silently continue with corrupt state.

### 1.4 Propagate errors in `MCPServersHandler.handleDelete` and `ProvidersHandler.handleDelete` (AUDIT §7.1, §7.2)
- **Files:** `Sources/ServerCore/MCPServersHandler.swift`, `Sources/ServerCore/ProvidersHandler.swift`
- **Change:** Replace `try?` + unconditional 204 with proper error propagation returning 500 on failure.

### 1.5 Fix `MenuBarViewModel.clearLog` inconsistency (AUDIT §7.4)
- **File:** `Sources/LLMServerUI/MenuBarViewModel.swift`
- **Change:** Only clear the in-memory log after receiving a 2xx response from the server DELETE.

### 1.6 Fix `SSEStream.writeChunk` silent drop (AUDIT §7.5)
- **File:** `Sources/ServerCore/SSEStream.swift` (or equivalent)
- **Change:** Return a `Result` or throw from `writeChunk` so callers can close the stream on encoding failure.
- **Callers to update:** `AnthropicHandler`, `GeminiHandler`, and any other generic `Encodable` SSE writers.

### 1.7 Log or surface MCP startup errors (AUDIT §7.6)
- **File:** `Sources/LLMServerPlus/CLICommandRunner.swift`
- **Change:** Replace `try?` on `mcpService.startStdioServer()` with a do/catch that at minimum logs via `os_log`.

### 1.8 Propagate `createDirectory` failure in `DetachedServerController` (AUDIT §7.7)
- **File:** `Sources/LLMServerCLI/DetachedServerController.swift`
- **Change:** Replace `try?` on directory creation with a thrown error or explicit `os_log`.

### 1.9 Surface `MenuBarViewModel.fetchLog` failures (AUDIT §7.3)
- **File:** `Sources/LLMServerUI/MenuBarViewModel.swift`
- **Change:** Stop silently swallowing log fetch failures. Add `@Published var logError: String?` and surface it in the UI, or at minimum log via `os_log` while keeping stale log data.
- **Why:** Silent failures hide operational issues and make stale log data misleading.

### 1.10 Honor `modelsDirectory` changes on reload and settings updates
- **Files:** `Sources/LLMServerPlus/CLICommandRunner.swift`, `Sources/ServerCore/LLMServer.swift`
- **Validated issue:** `modelServiceFactory` currently captures the initial `modelsDirectory`, and `localModelLister` is also fixed at server startup.
- **Change:** Rebuild local model services from `newConfig.modelsDirectory`, and make the server's local model lister reloadable alongside the model service so `/models/local` and local inference honor updated settings.
- **Why:** Changing the models directory via settings or reload does not fully take effect today.

---

## Phase 2 — Dead Code Removal (High Priority)

Mostly dead code or compatibility cleanup. Some items still have test or UI call sites and require caller updates before deletion.

### 2.1 Delete `CLICommandRunner.isDetachedServerRunning()` (AUDIT §1.1)
- Always returns `false`. Zero call sites.

### 2.2 Delete `CLICommandRunner.startServer(config:)` only (AUDIT §1.9)
- `startServer(config:)` is unused; `startEmbeddedServer` is used instead.
- `DetachedServerHandle` is still used by `LLMServerPlusUI` via `DetachedServerController.launchDetachedServer(...)` and must remain unless that runtime path is refactored.

### 2.3 Delete `MenuBarViewModel.discoveredModels` (AUDIT §1.2)
- Alias for `discoveredLocalModels`.
- Current call sites are in tests; update them to use `discoveredLocalModels` first, then delete the alias.

### 2.4 Delete `MenuBarViewModel.isRunning` (AUDIT §1.3)
- Duplicate of `isServerAvailable`.
- Current call sites are in tests; update them to use `isServerAvailable` first, then delete the alias.

### 2.5 Delete `StatusPanelView.secondaryPillLabel(_:icon:)` (AUDIT §1.4)
- Defined, never called.

### 2.6 Delete `MenuBarViewModelError.launchTimedOut` (AUDIT §1.5)
- Defined, never thrown.

### 2.7 Re-evaluate `ModelInfo.Format.safetensors` (AUDIT §1.7)
- **File:** `Sources/LLMServerModels/ModelInfo.swift`
- Single-case enum still exists and is only carrying `.safetensors` today.
- **Change:** Decide whether this should become a real multi-format model, collapse to a simpler representation, or stay as-is with a documented reason.

### 2.8 Remove `ServerConfig.relayEnabled` everywhere (AUDIT §1.6)
- Delete from `ServerConfig.swift`, `SettingsDTO.swift`, `SettingsPatchDTO` (in `SettingsHandler.swift`), tests, and any encode/decode paths. No relay feature exists.
- Update `API.md` because the settings payload shape changes.

### 2.9 Resolve `ModelsHealthHandler` overlap with `ModelsHandler` (AUDIT §1.8)
- **Confirmed:** `ModelsHealthHandler` IS routed (`Router.swift:69`, `RequestHandler.swift:417-418`).
- **Important nuance:** `ModelsHealthHandler` counts immediate subdirectories, while `ModelsHandler.handleLocalHealth()` counts whatever `localLister()` returns.
- **Change:** Decide the intended `/models/health` semantics first. Then either preserve the current raw-directory behavior in a consolidated implementation, or keep the dedicated handler.

### 2.10 Implement or delete `ProvidersHandler` health stubs (AUDIT §1.10)
- `handleAllHealth()` and `handleHealth(name:)` hard-code `reachable: false`.
- **Decision needed:** Either implement real async health probes or remove the endpoints and their routes entirely.

### 2.11 Resolve `GenerationScheduler.maxSlots` reachability (AUDIT §10.4)
- Current references appear to be test-only.
- **Change:** Decide whether to keep it as a supported utility for tests/future runtime logic, or delete it from production code.

---

## Phase 3 — Provider Layer Cleanup (Medium–High Priority)

Addresses findings from both AUDIT §3 and OPTOMIZE §1–§4.

### 3.1 Extract `URLSession.makePooledSession()` to a shared utility (AUDIT §3.2, OPTOMIZE §3)
- **New file:** `Sources/Providers/URLSession+Pooled.swift`
- Move `OpenAIProvider.makePooledSession()` here as an extension.
- Update `AnthropicProvider` to use the shared utility instead of `OpenAIProvider.makePooledSession()`.
- Update `ProviderTests/OpenAIProviderTests.swift` to target the new shared utility.

### 3.2 Remove redundant private DTOs from `GeminiProvider` (OPTOMIZE §1)
- **Validated with caveat:** The shared `GeminiModels` types cover the generate/stream payloads, but the provider still has local model-list response DTOs with no shared equivalent.
- **Change:** Migrate only the truly isomorphic generate/stream DTOs to `GeminiModels.*`. Either add shared list-response DTOs first or keep those list-only provider types local.

### 3.3 Remove redundant private DTOs from `AnthropicProvider` (OPTOMIZE §1)
- **Validated with caveat:** The shared `AnthropicModels` types cover message/request/response/stream shapes, but the provider still has local model-list response DTOs with no shared equivalent.
- **Nuance:** The private `AnthropicMessagesRequest.system: String?` is a simplified subset of `AnthropicModels.MessagesRequest.system: SystemContent?`. Migrating to the shared type is a correctness improvement, not a pure no-op refactor.
- **Change:** Migrate the chat/stream DTOs to `AnthropicModels.*`. Either add shared list-response DTOs first or keep those list-only provider types local.

### 3.4 Remove redundant private DTOs from `OpenAIProvider` (OPTOMIZE §1)
- `OpenAIModelsListResponse` / `OpenAIModelEntry` → replace with `OpenAIModels.ModelsResponse` / `OpenAIModels.ModelEntry`.
- `ProxyChatRequest` → instead of a full private struct, encode the forwarded request with a custom wrapper that strips `sessionId` and enforces `stream: Bool`.

### 3.5 Extract shared SSE parser (OPTOMIZE §2)
- **New file:** `Sources/Providers/SSELineParser.swift`
- Implement as an extension on `AsyncThrowingStream<Data, Error>` (or a free function) that strips the `data: ` prefix and yields raw payload `Data`.
- Replace the duplicated `Data([100, 97, 116, 97, 58, 32])` + `dropFirst(6)` blocks in all three providers.

### 3.6 Extract format conversion to dedicated mapper types (OPTOMIZE §4)
- **New file:** `Sources/Providers/AnthropicFormatMapper.swift`
  - `openAIToAnthropic(request:)` — used by `AnthropicProvider` when forwarding to remote Anthropic API
  - `anthropicToOpenAI(response:)` — used by `AnthropicProvider` when parsing remote Anthropic response
  - `anthropicToOpenAI(request:)` — used by `AnthropicHandler` for inbound client requests
  - `openAIToAnthropic(response:)` — used by `AnthropicHandler` for outbound client responses
- **New file:** `Sources/Providers/GeminiFormatMapper.swift` — same pattern for Gemini.
- All four conversion directions as `static` methods; fully unit-testable in isolation.

### 3.7 Remove `Providers` from `LLMServerUI` target dependencies (AUDIT §3.1)
- **File:** `Package.swift`
- `LLMServerUI` does not import `Providers`. Remove the dependency to enforce the intended layering.

---

## Phase 4 — Duplicated Logic & Shared Utilities (Medium Priority)

### 4.1 Add `ServerConfig.localBaseURL` computed property (AUDIT §6.1)
- **File:** `Sources/LLMServerModels/ServerConfig.swift`
- Prefer a safe helper `func localURL(path: String) -> URL?` that encapsulates `listenHost == "0.0.0.0" ? "127.0.0.1" : listenHost` + port via `URLComponents`.
- Replace duplicate URL-construction sites in `MenuBarViewModel.swift`, `MenuBarController.swift`, `CLICommandRunner.swift`, `DetachedServerController.swift`, and related callers.
- Preserve current failure handling for invalid hosts by returning `nil` instead of constructing invalid URLs.

### 4.2 Extract health aggregation helper (AUDIT §6.2)
- **File:** keep this as a private helper in `MenuBarViewModel.swift` for now, or move it to a new `HealthAggregator.swift` if a dedicated shared file is warranted.
- Extract the healthy/degraded/unhealthy aggregation logic duplicated across `refreshProviderDiagnostics()`, `refreshMCPDiagnostics()`, and `loadRuntimeDiagnostics()` into shared helpers.
- Do not block this item on the later `MenuBarViewModel` file decomposition phase.

### 4.3 Resolve `MLXGenerationBackend` / `ModelRuntime` duplication (AUDIT §6.3, §10.1)
- **Confirmed:** `ModelRuntime` is production-reachable via `MLXService`'s default runtime construction.
- Extract the ~8 shared helpers to `Sources/Inference/GenerationHelpers.swift`.
- Remove the `// MARK: - Duplicated private helpers` comment either way.

### 4.4 Extract `EnvEntry` to its own file (AUDIT §4.6, §6.4)
- **New file:** `Sources/LLMServerUI/EnvEntry.swift`
- Delete the copy-pasted definition from `MCPServerFormSheet.swift` and `ProviderFormSheet.swift`.

### 4.5 Unify `KeyValueRow` / `EnvVariableRow` (AUDIT §4.7)
- **New file:** `Sources/LLMServerUI/KeyValueRow.swift`
- Single parameterised view replacing both near-identical private structs.

---

## Phase 5 — Singleton Removal & Dependency Injection (Medium Priority)

### 5.1 Remove `InferenceProgressManager.shared` (AUDIT §4.1)
- Removing it at the bootstrap site alone is insufficient.
- Replace direct/default singleton usage across `ModelRuntime`, `MLXGenerationBackend`, and `StreamAccumulator` with injected dependencies threaded from the top-level construction sites.

### 5.2 Remove `CacheDiskCoordinator.shared` (AUDIT §4.2)
- Removing it at the bootstrap site alone is insufficient.
- Make `KVCacheStore` accept a disk coordinator dependency and thread it from the runtime/backend construction sites instead of calling `CacheDiskCoordinator.shared` internally.

### 5.3 Introduce `ProviderFactory` protocol (AUDIT §3.3)
- Replace the string-literal switch in `CLICommandRunner.buildProviders(from:)` and `testProvider(name:)` with a registry-based factory approach.
- Preserve the current behavior where unknown provider names default to an OpenAI-compatible provider implementation carrying the configured custom name.
- Adding a new built-in provider should require registering a factory, not editing multiple switches.

---

## Phase 6 — Structural / Consistency Fixes (Medium Priority)

### 6.1 Move `SettingsPatchDTO` to `LLMServerModels` (AUDIT §4.4)
- **New file:** `Sources/LLMServerModels/SettingsPatchDTO.swift`
- Remove inline definition from `SettingsHandler.swift`.
- Use the post-Phase-2 shape with `relayEnabled` already removed.

### 6.2 Move response DTOs to `LLMServerModels` (AUDIT §4.5)
- `LocalModelsHealthResponse`, `RemoteModelsHealthResponse` → `Sources/LLMServerModels/`
- `ProviderHealthEntry`, `ProvidersHealthResponse` → `Sources/LLMServerModels/`
- If `ModelsHealthHandler` remains after Phase 2.9, move `ModelsHealthResponse` too.

### 6.3 Make `MCPHandler` internal (AUDIT §4.3)
- Change `public struct MCPHandler` to `struct MCPHandler` to match all other handlers in `ServerCore`.

### 6.4 Move `NullMCPService` to its own file (AUDIT §2.5, §3.4)
- **New file:** `Sources/ServerCore/NullMCPService.swift`

### 6.5 Fix `MenuBarViewModel` two-phase init (AUDIT §9.3)
- Pass `stopServerAction`, `quitMenuBarAction`, `quitAllAction` as `init` parameters with `{}` defaults.
- Update `MenuBarController` and tests to supply the closures at initialization time instead of assigning them afterward.

### 6.6 Fix `KVCacheStore.saveToDisk` silent failure (AUDIT §10.3)
- Add `os_log` on catch; surface to caller if recovery is possible.

---

## Phase 7 — Test Coverage (Medium Priority)

### 7.1 `CLICommandRunnerTests.swift`
- Cover `buildProviders` (provider registry), `loadConfig` (file I/O + defaults).

### 7.2 `ServerLaunchCommandBuilderTests.swift`
- Cover flag construction and port/host permutations.

### 7.3 `DetachedServerControllerTests.swift`
- Cover health polling loop, termination fallback, `postShutdown` retry using a mock HTTP server.

### 7.4 `ServerProcessStateTests.swift`
- Cover the three branches of `ServerProcessState.claim`.

### 7.5 `MenuBarViewModelTests.swift` — `fetchLog` failure behavior
- After Phase 1.9, add coverage asserting that log fetch failures preserve stale data and surface an error state or log path.

### 7.6 `MenuBarViewModelTests.swift` — `clearLog` failure behavior
- Assert that in-memory log is preserved when the server DELETE returns an error.

### 7.7 Format mapper tests
- After Phase 3.6, add unit tests for all four conversion directions in each mapper.

### 7.8 SSE parser tests
- After Phase 3.5, add unit tests for `SSELineParser` covering valid lines, `[DONE]` sentinel, and malformed input.

---

## Phase 8 — SRP / File Decomposition (Low Priority)

These improve long-term maintainability but carry higher refactor risk. Defer until Phases 1–7 are complete.

### 8.1 Decompose `SettingsView.swift` (AUDIT §2.1)
- Extract into: `ServerSettingsSection.swift`, `ProvidersSettingsSection.swift`, `MCPSettingsSection.swift`, `ModelsSettingsSection.swift`, `LoggingSettingsSection.swift`, `FeaturesSettingsSection.swift`.

### 8.2 Decompose `MenuBarViews.swift` (AUDIT §2.2)
- Extract into: `StatusPillView.swift`, `QuickActionsView.swift`, `ModelPickerView.swift`, etc.

### 8.3 Decompose `MenuBarViewModel.swift` (AUDIT §2.3, §9)
- Extract to: `SettingsFormViewModel`, `DiagnosticsPoller` (actor), `ServerDiagnosticsLoader`, `MenuBarLogStore` (actor).
- Move standalone types per AUDIT §9.1 table.

### 8.4 Decompose `CLICommandRunner.swift` (AUDIT §2.4)
- Extract stress-test logic to `StressTestRunner.swift`.
- Extract provider/MCP builder logic to dedicated factory types.

---

## Phase 9 — Cosmetic / Style (Low Priority)

### 9.1 Remove all `// MARK:` comments (AUDIT §4.8)
### 9.2 Remove inline format-hint comments (AUDIT §5.1)
### 9.3 Remove stale inline comments after behavior fixes land
- Remove `MenuBarViewModel.fetchLog()`'s `keep stale log on failure` comment after Phase 1.9 resolves the underlying behavior.

---

## Recommended Decisions

These recommendations resolve the remaining forks in the plan so an implementation agent can proceed without reopening design questions unless the user explicitly overrides them.

| Item | Recommended decision | Why |
|---|---|---|
| Provider health endpoints | **Keep `/providers/health` and `/providers/:name/health` and implement real async probes** | The issue is the current stubbed behavior, not the endpoint shape. These endpoints are useful operational APIs once they report actual provider reachability and latency instead of hard-coded values. |
| `/models/health` semantics | **Keep the endpoint but define it in terms of validated local models** and consolidate the implementation into `ModelsHandler.handleLocalHealth()` | This matches actual serving capability better than counting raw subdirectories. Update tests and `API.md` to reflect that the count is validated models, not arbitrary folders. |
| `ModelInfo.Format` | **Keep the enum for now** | It is redundant today but harmless, and removing it creates API churn for little gain. Revisit only if model format handling stays single-format after the larger refactor lands. |
| OpenAI `ProxyChatRequest` | **Replace with a custom `Encodable` wrapper** local to `OpenAIProvider` | This avoids a large duplicate DTO while still controlling forwarded fields and `stream` behavior. |
| Gemini/Anthropic list DTOs | **Keep provider-local list DTOs unless a second caller appears** | Shared request/response/stream models are worth centralizing; list-response DTOs currently have a single caller each and do not justify extra shared API surface yet. |

---

## Implementation Notes

- `API.md` currently documents `relayEnabled`, `/models/health`, and `/providers/health`. Any phase that removes or changes those surfaces must update `API.md` in the same change.
- Provider health endpoints are retained. Their implementation should probe the configured remote providers and report real reachability/latency instead of stubs.
- If the recommended `/models/health` consolidation is followed, redirect `ModelsHealthHandler` tests to the surviving implementation rather than leaving parallel coverage.

---

## Execution-Ready Checklist

Use this checklist when implementing the plan. Complete items in order and do not start the next unchecked item until the current item is green.

### Phase 1 Checklist
- [ ] Replace `CLICommandRunner`'s semaphore-based management requests with async URLSession calls.
- [ ] Split management helpers by HTTP method so `/health` uses `GET` and `/v1/shutdown` / `/v1/reload` use `POST`.
- [ ] Fix `KVCacheStore.defaultCacheDirectory()` force-unwrap with a safe fallback.
- [ ] Make `KVCacheStore.deepCopyCache(_:)` throw a typed error and update call sites to recover safely.
- [ ] Return failure from `MCPServersHandler.handleDelete` and `ProvidersHandler.handleDelete` instead of unconditional 204.
- [ ] Make `MenuBarViewModel.clearLog()` preserve in-memory log data on non-2xx DELETE responses.
- [ ] Make `SSEStream.writeChunk` report encoding failure to callers and update SSE handlers accordingly.
- [ ] Log or surface MCP stdio startup failures instead of swallowing them.
- [ ] Propagate or explicitly log detached log-directory creation failures.
- [ ] Surface or log `fetchLog()` failures while preserving stale log data.
- [ ] Make server reload/settings changes rebuild local model services and local model listing from the updated `modelsDirectory`.
- [ ] Run `swift build` and `swift test`.

### Phase 2 Checklist
- [ ] Delete `CLICommandRunner.isDetachedServerRunning()`.
- [ ] Delete `CLICommandRunner.startServer(config:)` and keep `DetachedServerHandle` intact.
- [ ] Update tests to use `discoveredLocalModels`, then delete `MenuBarViewModel.discoveredModels`.
- [ ] Update tests to use `isServerAvailable`, then delete `MenuBarViewModel.isRunning`.
- [ ] Delete `StatusPanelView.secondaryPillLabel(_:icon:)`.
- [ ] Delete `MenuBarViewModelError.launchTimedOut`.
- [ ] Remove `relayEnabled` from source, tests, and `API.md`.
- [ ] Consolidate `/models/health` onto validated local-model semantics and remove `ModelsHealthHandler.swift` if no longer needed.
- [ ] Keep provider health endpoints, but replace stubbed responses with real async reachability checks and update tests to assert real behavior.
- [ ] Decide whether `GenerationScheduler.maxSlots` stays as test support or is removed from production code.
- [ ] Run `swift build` and `swift test`.

### Phase 3 Checklist
- [ ] Extract shared pooled `URLSession` creation into `URLSession+Pooled.swift`.
- [ ] Update provider tests to target the shared pooled-session utility.
- [ ] Migrate Gemini generate/stream DTO usage to `GeminiModels.*` while keeping list DTOs local.
- [ ] Migrate Anthropic message/response/stream DTO usage to `AnthropicModels.*` while keeping list DTOs local.
- [ ] Replace OpenAI list DTOs with `OpenAIModels.ModelsResponse` / `ModelEntry`.
- [ ] Replace `ProxyChatRequest` with a focused custom `Encodable` wrapper.
- [ ] Extract shared SSE parsing into `SSELineParser.swift` and adopt it in all providers.
- [ ] Extract Anthropic and Gemini format mappers into dedicated files and reuse them from handlers/providers.
- [ ] Remove `Providers` from the `LLMServerUI` target dependencies.
- [ ] Run `swift build` and `swift test`.

### Phase 4 Checklist
- [ ] Add a safe `ServerConfig` local URL helper and replace duplicate localhost URL construction.
- [ ] Extract shared service health aggregation helpers used by provider/MCP/runtime diagnostics.
- [ ] Extract shared generation helpers from `MLXGenerationBackend` / `ModelRuntime`.
- [ ] Extract `EnvEntry` to its own file.
- [ ] Unify `KeyValueRow` / `EnvVariableRow` into one reusable view.
- [ ] Run `swift build` and `swift test`.

### Phase 5 Checklist
- [ ] Remove `InferenceProgressManager.shared` by injecting progress tracking dependencies from top-level construction.
- [ ] Remove `CacheDiskCoordinator.shared` by injecting a disk coordinator into `KVCacheStore` and its owners.
- [ ] Replace provider string switches with a registry/factory approach while preserving custom OpenAI-compatible fallback behavior.
- [ ] Run `swift build` and `swift test`.

### Phase 6 Checklist
- [ ] Move `SettingsPatchDTO` to `LLMServerModels` using the post-`relayEnabled` shape.
- [ ] Move handler-owned response DTOs to `LLMServerModels`.
- [ ] Make `MCPHandler` internal.
- [ ] Move `NullMCPService` to its own file.
- [ ] Convert `MenuBarViewModel` action closure assignment to initializer injection.
- [ ] Add logging or recovery for `KVCacheStore.saveToDisk` failures.
- [ ] Run `swift build` and `swift test`.

### Phase 7 Checklist
- [ ] Add `CLICommandRunnerTests.swift`.
- [ ] Add `ServerLaunchCommandBuilderTests.swift`.
- [ ] Add `DetachedServerControllerTests.swift`.
- [ ] Add `ServerProcessStateTests.swift`.
- [ ] Add `MenuBarViewModel.fetchLog` failure coverage.
- [ ] Add `MenuBarViewModel.clearLog` failure coverage.
- [ ] Add format mapper tests.
- [ ] Add SSE parser tests.
- [ ] Run `swift build` and `swift test`.

### Phase 8 Checklist
- [ ] Decompose `SettingsView.swift` into focused section files.
- [ ] Decompose `MenuBarViews.swift` into focused component files.
- [ ] Decompose `MenuBarViewModel.swift` into focused support types.
- [ ] Decompose `CLICommandRunner.swift` into dedicated support types.
- [ ] Run `swift build` and `swift test`.

### Phase 9 Checklist
- [ ] Remove remaining `// MARK:` comments.
- [ ] Remove inline format-hint comments.
- [ ] Remove now-stale comments after the underlying behavior is fixed.
- [ ] Run `swift build` and `swift test`.

---

## Decision Required Before Implementation

Only reopen these if the user wants to override the recommended defaults above.

| Item | Decision needed |
|---|---|
| Provider health endpoints | Default: keep the endpoints and implement real probes |
| `/models/health` semantics | Default: count validated local models and consolidate onto `ModelsHandler` |
| `ModelInfo.Format` | Default: keep the enum for now |
| OpenAI `ProxyChatRequest` replacement | Default: use a focused custom `Encodable` wrapper |
| Gemini/Anthropic list DTOs | Default: keep them provider-local unless a second caller appears |

---

## Execution Rules

1. Phases execute in order. No phase may start until the previous is approved and green.
2. Each item is a single focused commit: `swift build` clean + `swift test` green before committing.
3. No comments added to source files.
4. One primary type per file.
5. Respect the module layering: `LLMServerModels` ← `Inference`/`Providers`/`ServerCore` ← `LLMServerPlus` / `LLMServerUI`.
6. If an item changes a public HTTP payload, route, or CLI behavior, update `API.md` in the same phase.
7. If an item removes or renames symbols that are still referenced by tests, update the tests in the same item rather than leaving a temporary compatibility layer.
