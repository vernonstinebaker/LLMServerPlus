# LLMServerPlus Code Review: Analysis & Remediation Plan

> Generated from a thorough file-by-file, method-by-method review of every source and test file.

---

## Table of Contents

1. [Functional Bugs](#1-functional-bugs)
2. [Dead Code](#2-dead-code)
3. [Unused Imports](#3-unused-imports)
4. [Duplicate Types & Code](#4-duplicate-types--code)
5. [Visibility / Access Control](#5-visibility--access-control)
6. [Test Cleanup](#6-test-cleanup)
7. [Execution Order](#7-execution-order)

---

## 1. Functional Bugs

### 1a. `MLXService` does not expose scheduler metrics — CRITICAL

**Files:**
- `Sources/Inference/MLXService.swift` — missing `queueDepth()` and `activeSlotCount()` implementations
- `Sources/Inference/ModelRuntime.swift:350` — `activeSlotCount()` exists but is never called
- `Sources/Inference/ModelRuntime.swift:354` — `pendingQueueDepth()` exists but is never called
- `Sources/ServerCore/OpenAIHandler.swift:37,38,66,67` — calls `queueDepth()` and `activeSlotCount()`, always gets `0`

**Problem:** `MLXService` conforms to `ModelService` but doesn't implement `queueDepth()` or `activeSlotCount()`. These fall through to the default implementations in the `ModelService` protocol extension (returning `0`). The scheduler metrics in `ModelRuntime` are completely invisible to consumers. The `X-Queue-Depth` and `X-Active-Slots` HTTP response headers always report `0`.

**Fix:**
1. In `MLXService.swift`, add:
   ```swift
   public func queueDepth() async -> Int {
       await runtime?.pendingQueueDepth() ?? 0
   }
   public func activeSlotCount() async -> Int {
       await runtime?.activeSlotCount() ?? 0
   }
   ```
2. `ModelRuntime.pendingQueueDepth()` is currently `private` — change to `public` (or `package`).

> Re-review note: The underlying metrics bug looks real, but this fix text is stale against the current code. `ModelRuntime.pendingQueueDepth()` is already `public`, not `private`, and `MLXService.runtime` is typed as `any ModelRuntimeServing`, so the suggested calls in `MLXService` will not compile until the protocol exposes these metrics (or `MLXService` stops erasing the concrete runtime type). The "never called" note is also stale because tests already call both runtime metric methods directly.
>
> **Confirmed (second pass):** `SchedulerTests.swift` calls `runtime.pendingQueueDepth()` and `runtime.activeSlotCount()` directly on `ModelRuntime` (e.g. lines 109, 931, 968), bypassing `MLXService` entirely. The fix requires either (a) adding `pendingQueueDepth()` and `activeSlotCount()` to the `ModelRuntimeServing` protocol so `MLXService` can forward them, or (b) having `MLXService` hold a concrete `ModelRuntime` instead of `any ModelRuntimeServing`. The fix code snippet using `runtime?.activeSlotCount()` with optional chaining (`?.`) is also wrong — `MLXService.runtime` is non-optional (`let runtime: any ModelRuntimeServing`).

---

### 1b. Priority dropped on cache-miss retry

**File:** `Sources/Inference/ModelRuntime.swift:572-578`

**Problem:** In `generateEventStream`, when a cache error triggers a retry, the catch block creates a new `GenerationParameters` without forwarding `params.priority`. The retry silently downgrades to `.normal`.

**Fix:** In the catch block that retries, forward the original priority:
```swift
GenerationParameters(
    ...existing fields...,
    priority: params.priority
)
```

> **Confirmed:** Bug is real and fix is correct. `SchedulerTests.swift` has extensive priority-ordering tests (e.g., `highPriorityJumpsQueue`, `lowPriorityStaysBehindNormal`) that rely on `GenerationParameters.priority` being preserved end-to-end, but the cache-miss retry path at `ModelRuntime.swift:572-578` is not covered by those tests — they exercise the main dispatch path only.

---

### 1c. Non-deterministic provider routing

**File:** `Sources/ServerCore/ModelServiceRouter.swift:37-38`

**Problem:** `for (name, provider) in providers` iterates a `Dictionary`. If two provider names are prefixes of each other (e.g., "openai" and "openai-beta"), the matching is order-dependent and non-deterministic across runs.

**Fix:** Sort providers by name length descending before iteration:
```swift
let sorted = providers.sorted { $0.key.count > $1.key.count }
for (name, provider) in sorted {
    ...
}
```

> **Confirmed:** Bug is real. Fix is correct as stated. No test currently covers the multi-provider prefix-overlap scenario.

---

### 1d. Inconsistent GeminiProvider transport default

**File:** `Sources/Providers/GeminiProvider.swift:10`

**Problem:** `GeminiProvider` defaults to bare `URLSession.shared` (no connection pooling, no custom timeout). `OpenAIProvider` uses a tuned `makePooledSession()` with `httpMaximumConnectionsPerHost: 20`, `timeoutIntervalForRequest: 120`, and pipelining enabled.

**Fix:** Change `GeminiProvider.init` to use `OpenAIProvider.makePooledSession()` as the default transport, or extract the session factory to a shared location.

> Re-review note: I disagree with classifying this as a functional bug. This is a transport/performance consistency issue relative to `OpenAIProvider`, but I did not find evidence of incorrect behavior caused by `URLSession.shared` itself.

> **Confirmed (second pass):** `GeminiProviderTests.swift` injects a `TestHTTPTransport` and makes no assertions about connection pooling or timeouts. The issue is a consistency gap, not a proven failure mode.

---

### 1e. Anthropic handler silently drops `tools`, `toolChoice`, `topK`

**File:** `Sources/ServerCore/AnthropicHandler.swift:110-146` (the `anthropicToOpenAI()` method)

**Problem:** The `anthropicToOpenAI()` conversion decodes `tools`, `toolChoice`, and `topK` from the incoming Anthropic request but never translates them into the OpenAI request. These parameters are silently discarded, causing unexpected behavior for callers who set them.

**Fix options:**
- **Option A (complete):** Implement translation of `tools` → OpenAI `tools`, `toolChoice` → OpenAI `tool_choice`, `topK` → include in request params.
- **Option B (honest):** Return a `400` error when `tools` or `toolChoice` are present, indicating these are not yet supported via the Anthropic compatibility layer.

> **Confirmed:** Bug is real. No test in `AnthropicEndpointIntegrationTests.swift` covers `tools` or `toolChoice` forwarding. The `AnthropicModels.ToolDefinition.inputSchema` type is `[String: String]` (as noted in item 9 of Section 2), which would be an additional correctness issue if translation were implemented — JSON Schema requires nested objects, not `[String: String]`.

---

## 2. Dead Code

### Sources — Remove entirely

| # | File | Line(s) | Item | Notes |
|---|------|---------|------|-------|
| 1 | `Inference/InferenceLogger.swift` | 4 | `logger` property (Swift `Logging.Logger`) | Never referenced anywhere. After removing, also remove `import Logging` (line 1). |
| 2 | `Inference/GenerationTypes.swift` | 94 | `StreamingToolHint.isSentinel(_:)` | Never called from anywhere. |
| 3 | `Inference/InferenceProgressManager.swift` | 36 | `prefillWillStartAsync(tokenCount:)` | Never called. |
| 4 | `Inference/InferenceProgressManager.swift` | 40 | `prefillDidFinishAsync()` | Never called. |
| 5 | `Inference/KVCacheStore.swift` | 187 | `clearAll()` method | Public but never called from production or tests. |
| 6 | `Inference/StreamAccumulator.swift` | 18 | `onGeneratedTokenIds` parameter and all associated plumbing | The sole call site in `ModelRuntime.swift:545` always passes `nil`. Remove the parameter, the stored property, and the invocation at line 335. |
| 7 | `LLMServerModels/AnthropicModels.swift` | 143-154 | `ContentBlock.ToolUseBlock` struct | Never constructed or accessed. |
| 8 | `LLMServerModels/AnthropicModels.swift` | 156-171 | `ContentBlock.ToolResultBlock` struct | Never constructed or accessed. |
| 9 | `LLMServerModels/AnthropicModels.swift` | 210-225 | `AnthropicModels.ToolDefinition` struct | Never referenced outside its own definition. Also has a type design bug: `inputSchema` is `[String: String]` but JSON Schema requires nested objects. |
| 10 | `LLMServerModels/AnthropicModels.swift` | 229-245 | `AnthropicModels.ToolChoice` enum + `SpecificToolChoice` | Only used in decode round-trip tests, never in production handling. |
| 11 | `LLMServerModels/AnthropicModels.swift` | 332 | `StreamEvent.messageStop` case | Never constructed; raw JSON string used instead at `AnthropicHandler.swift:89,100`. |
| 12 | `LLMServerModels/AnthropicModels.swift` | 333 | `StreamEvent.ping` case | Never constructed. |
| 13 | `LLMServerModels/AnthropicModels.swift` | 334, 422-440 | `StreamEvent.error(ErrorEvent)` case + `ErrorEvent` + `ErrorDetail` | Never constructed. |
| 14 | `LLMServerModels/RemoteProviderConfig.swift` | 24-26 | `openai(...)` static factory | Never called; CLI uses `.custom(...)` at `CLICommandRunner.swift:323`. |
| 15 | `LLMServerModels/RemoteProviderConfig.swift` | 28-30 | `gemini(...)` static factory | Never called. |
| 16 | `LLMServerModels/ServerConfig.swift` | 75-99 | `with(...)` copy-mutation helper | Never called from anywhere. |
| 17 | `LLMServerModels/RequestPriority.swift` | 6-8 | `<` operator (Comparable conformance) | Never called; priority is constructed and passed through but never compared. Keep if `Comparable` is needed semantically. |
| 18 | `LLMServerModels/OpenAIModels.swift` | 246-249 | `ResponseFormat` struct | Decoded from requests but never read or acted upon. The server ignores `response_format` entirely. |
| 19 | `LLMServerModels/ProviderError.swift` | 3 | `.missingAPIKey` case | Never thrown or caught anywhere. |
| 20 | `LLMServerModels/ProviderError.swift` | 5 | `.invalidResponse` case | Never thrown or caught anywhere. |
| 21 | `ServerCore/OpenAIHandler.swift` | 23-26 | `handleChatCompletion(body:priority:)` | Only called from tests; `RequestHandler` always calls `handleChatCompletionWithHeaders` instead. |
| 22 | `ServerCore/OpenAIHandler.swift` | 107, 113 | Second `keepAliveTask.cancel()` on line 113 | Redundant — already cancelled on line 107 inside the loop, or on line 118 in the natural path. |
| 23 | `LLMServerUI/MenuBarViewModel.swift` | 152 | `mcpSummaryText` computed property | Never referenced in production or tests. |
| 24 | `LLMServerUI/MenuBarViewModel.swift` | 157 | `reload()` method | Never called by any production code or test. |
| 25 | `LLMServerUI/MenuBarViewModel.swift` | 286 | `openModelsDirectory()` | Never called. |
| 26 | `LLMServerUI/MenuBarViewModel.swift` | 290 | `revealConfig()` | Never called. |
| 27 | `LLMServerUI/MenuBarViewModel.swift` | 401 | `defaultRuntimeDiagnosticsProvider()` free function | Private, never called. `MenuBarController` passes its own closure. |
| 28 | `LLMServerUI/MenuBarViews.swift` | 398-421 | `StaticValueField` view | Never referenced anywhere. |
| 29 | `LLMServerUI/MenuBarViews.swift` | 446-467 | `InlineNoticeView` view | Never referenced anywhere. |
| 30 | `LLMServerPlus/WindowManager.swift` | 64-67 | `closeOnboarding()` method | Never called — onboarding window never closes after completion. **Also a UX bug.** |

**Re-review notes:**
- Item 5 (`KVCacheStore.clearAll()`) is not dead: it is used in `Tests/InferenceTests/KVCacheStoreTests.swift` and `Tests/InferenceTests/PrefillDecodeSplitTests.swift`.
- Items 7-10 and 11-13 are not straightforward dead code. They are part of the Anthropic wire-model / `Codable` surface: `ContentBlock` decodes `tool_use` and `tool_result`, `MessagesRequest` exposes `tools` and `toolChoice`, and removing `StreamEvent` cases would narrow a public compatibility model even if current handlers do not emit every case yet.
- Item 17 (`RequestPriority.<`) is not dead: `ModelRuntime` uses priority comparison when inserting pending requests.
- Item 18 (`OpenAIModels.ResponseFormat`) is not dead: `Providers/OpenAIProvider.swift` forwards it in `ProxyChatRequest`.
- Item 21 (`OpenAIHandler.handleChatCompletion(body:priority:)`) is only used in-repo by tests, but it is still a `public` convenience API. I would not classify it as dead code without an explicit API-surface decision.
- Item 22 (the second `keepAliveTask.cancel()`) is not redundant as written. The post-loop cancel is needed when the stream completes without ever entering the loop body.
- Item 19/20 (`ProviderError.missingAPIKey` / `.invalidResponse`): **confirmed dead**; never thrown or caught anywhere in production or tests. However, the file path in the table is wrong — these cases are in `Sources/Providers/ProviderError.swift`, not `LLMServerModels/ProviderError.swift`.
- Item 30 (`WindowManager.closeOnboarding()`): **confirmed dead** — only occurrence in the codebase is the definition itself. The file is in `Sources/LLMServerUI/WindowManager.swift`, not `Sources/LLMServerPlus/WindowManager.swift` as the table implies.
- Items 23-26 (`MenuBarViewModel` dead methods): `mcpSummaryText`, `reload()`, `openModelsDirectory()`, `revealConfig()` — confirmed dead; `MenuBarViewModelTests.swift` and `SettingsViewTests.swift` do not call any of them.
- Items 28-29 (`StaticValueField`, `InlineNoticeView`): confirmed dead; not used in any test or production view.
- Item 27 (`defaultRuntimeDiagnosticsProvider()`): confirmed dead; `MenuBarController` always passes an explicit closure.

---

## 3. Unused Imports

Remove these imports from the specified files:

| # | File | Import | Reason |
|---|------|--------|--------|
| 1 | `Inference/InferenceLogger.swift:1` | `import Logging` | Only used for the dead `logger` property. Remove after removing `logger`. |
| 2 | `Inference/MLXGenerationEngine.swift:3` | `import Logging` | No `Logger` usage in this file; uses `oslog`/`signposter` from `InferenceLogger`. |
| 3 | `Inference/RuntimeConfig.swift:5` | `import Tokenizers` | No `Tokenizer` types referenced in this file. |
| 4 | `LLMServerModels/ModelService.swift:1` | `import Foundation` | Only uses Swift stdlib types (`Sendable`, `Int`). |
| 5 | `Providers/ProviderService.swift:1` | `import Foundation` | Only uses Swift stdlib types. |
| 6 | `Providers/ProviderError.swift:1` | `import Foundation` | Only uses Swift stdlib types (`Error`, `Sendable`, `String`). |
| 7 | `ServerCore/RequestHandler.swift:5` | `import NIOPosix` | No NIOPosix-specific types used (`Channel`, `ChannelHandlerContext`, `EventLoop` are all from NIOCore). |
| 8 | `ServerCore/Router.swift:2` | `import NIOCore` | No NIOCore types used (`HTTPMethod` is from NIOHTTP1). |
| 9 | `ServerCore/Router.swift:1` | `import Foundation` | All `String` operations used (`hasPrefix`, `firstIndex(of:)`, etc.) are Swift stdlib. |
| 10 | `ServerCore/RequestPolicy.swift:1` | `import Foundation` | `Set<String>` and string operations are Swift stdlib. |
| 11 | `LLMServerUI/MenuBarViewModel.swift:5` | `import Providers` | No types from `Providers` module are used. `OpenAIModels` and `MCPStatusResponse` are in `LLMServerModels`. |
| 12 | `LLMServerUI/MenuBarViews.swift:1` | `import AppKit` | All types are SwiftUI views; no AppKit types directly used. |
| 13 | `LLMServerUI/MenuBarViews.swift:3` | `import LLMServerModels` | No model types referenced in this file. |
| 14 | `LLMServerUI/OnboardingView.swift:2` | `import LLMServerModels` | No model types directly referenced; passes through `viewModel` only. |
| 15 | `LLMServerUI/StatusPanelView.swift:3` | `import LLMServerModels` | No model types directly referenced. |
| 16 | `LLMServerPlus/App.swift:5` | `import LLMServerModels` | Not directly referenced; accessed through `LLMServerCLI`/`LLMServerUI`. |
| 17 | `LLMServerPlus/App.swift:7` | `import Inference` | Not directly referenced. |
| 18 | `LLMServerPlus/App.swift:8` | `import Providers` | Not directly referenced. |
| 19 | `LLMServerPlus/App.swift:9` | `import ServerCore` | Not directly referenced. |
| 20 | `LLMServerPlus/MenuBarController.swift:7` | `import Inference` | Not directly referenced. |
| 21 | `LLMServerPlus/MenuBarController.swift:8` | `import ServerCore` | Not directly referenced. |
| 22 | `LLMServerCLI/ServerLaunchCommandBuilder.swift:1` | `import Foundation` | Only uses string interpolation and array construction (stdlib). |
| 23 | `Tests/IntegrationTests/AnthropicEndpointIntegrationTests.swift` | `import LLMServerUI` | No UI types used in this integration test. |

---

## 4. Duplicate Types & Code

### 4a. Duplicate `CacheBox` private class

**Locations:**
- `Sources/Inference/MLXGenerationEngine.swift:24`
- `Sources/Inference/KVCacheStore.swift:6`

Both are `private class CacheBox` with identical structure (wrapping `[any MLX.AnyMLXArray]`).

**Fix:** Create `Sources/Inference/CacheBox.swift`:
```swift
import MLX

final class CacheBox: @unchecked Sendable {
    let cache: [any MLX.AnyMLXArray]
    init(_ cache: [any MLX.AnyMLXArray]) { self.cache = cache }
}
```
Remove the private definitions from both files and import `CacheBox` instead.

> Re-review note: The duplication is real, but the type description in this plan is stale. Both existing `CacheBox` definitions wrap `[any KVCache]`, not `[any MLX.AnyMLXArray]`.

---

### 4b. Triplicated `errorJSON(_:)` method

**Locations:**
- `Sources/ServerCore/AnthropicHandler.swift:180`
- `Sources/ServerCore/OpenAIHandler.swift:174`
- `Sources/ServerCore/MCPHandler.swift:53`

Each has a slightly different JSON shape but all use `SSEStream.jsonEscape()` for the same purpose — formatting error responses as JSON.

**Fix:** Create `Sources/ServerCore/HandlerErrorHelpers.swift`:
```swift
import Foundation
import LLMServerModels

enum HandlerErrorHelpers {
    static func errorJSON(_ message: String, type: String = "server_error") -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"\#(type)"}}"#
    }
}
```
Replace all three `errorJSON` methods with calls to `HandlerErrorHelpers.errorJSON(...)`.

> Re-review note: I disagree with blindly merging these into one formatter. The handlers intentionally emit different JSON envelopes (`Anthropic` has a top-level `"type":"error"`, `OpenAI` and `MCP` do not). A shared escaping helper may be fine, but a single shared `errorJSON(_:)` implementation would be easy to get semantically wrong.

---

### 4c. Duplicate HTTP response writing

**Locations:**
- `Sources/ServerCore/RequestHandler.swift:254` (`writeResponse`)
- `Sources/ServerCore/OpenAIHandler.swift:156` (`writeNonStreamResponse`)

Both construct an `HTTPResponseHead`, write a `ByteBuffer` body, and manage channel close.

**Fix:** Extract a shared function to `SSEStream.swift` or a new `ResponseWriter.swift`:
```swift
static func writeNonStreamResponse(
    context: NIOLoopBound<ChannelHandlerContext>,
    status: HTTPResponseStatus,
    headers: HTTPHeaders,
    body: String
) {
    // shared implementation
}
```
Replace both call sites.

> Re-review note: These implementations are similar but not actually identical. `RequestHandler.writeResponse` closes the channel after flush; `OpenAIHandler.writeNonStreamResponse` currently just writes via the loop-bound context. I would treat this as "similar code" rather than a safe mechanical dedup.

---

### 4d. Duplicate request-building in providers

**Locations:**
- `Sources/Providers/OpenAIProvider.swift:72-78` and `94-99`
- `Sources/Providers/GeminiProvider.swift:51-55` and `82-86`

Both providers repeat nearly identical `URLRequest` construction code in `completeChat()` and `streamChat()`.

**Fix:** In each provider, extract:
```swift
private func makeChatURL(stream: Bool) throws -> URL { ... }
private func makeChatRequest(url: URL, stream: Bool) throws -> URLRequest { ... }
```

---

### 4e. `GeminiStreamChunk` is structurally identical to `GeminiGenerateResponse`

**File:** `Sources/Providers/GeminiProvider.swift:232-235`

Both are `Decodable` with identical fields: `candidates: [GeminiCandidate]?` and `usageMetadata: GeminiUsage?`.

**Fix:** Remove `GeminiStreamChunk`. Use `GeminiGenerateResponse` on line 104 where `GeminiStreamChunk` is currently decoded.

---

### 4f. `HTTPTransport` protocol in wrong file

**File:** `Sources/Providers/OpenAIProvider.swift:4-26`

The `HTTPTransport` protocol and its `URLSession` conformance should be in their own file per AGENTS.md ("one primary type per file").

**Fix:** Create `Sources/Providers/HTTPTransport.swift` containing the protocol and the `URLSession` extension. Both `OpenAIProvider.swift` and `GeminiProvider.swift` already import from the `Providers` module.

---

### 4g. Redundant MCPHandler instantiation in RequestHandler

**File:** `Sources/ServerCore/RequestHandler.swift:181, 200, 219`

Three separate `MCPHandler(mcpService: mcpService)` instances created within the same switch statement. Since `MCPHandler` is a stateless struct, this is cheap but unnecessary.

**Fix:** Create a single `let mcpHandler = MCPHandler(mcpService: mcpService)` before the switch and reuse it for all three MCP routes.

> **Correction:** This fix as written will not compile. The three MCP cases that instantiate `MCPHandler` are guarded by `guard config.mcpEnabled, let mcpService else { ... }` — they only run after `mcpService` is unwrapped. The `.mcpHealth` case (which the plan omits) uses `mcpService ?? NullMCPService()` as a fallback and runs even when `mcpService` is `nil`. A pre-switch `let mcpHandler = MCPHandler(mcpService: mcpService)` would require `mcpService` to be non-optional at that scope, which it is not. The dedup would only be valid within the guard-unwrapped scope and could not be shared with `.mcpHealth`.

---

### 4h. Redundant `GeminiGenerationConfig.CodingKeys`

**File:** `Sources/Providers/GeminiProvider.swift:199-204`

The CodingKeys explicitly map snake_case keys, but the raw values (`"topP"`, `"maxOutputTokens"`, `"stopSequences"`) already match the property names exactly. These produce identical output to auto-synthesized keys.

**Fix:** Remove the `CodingKeys` enum entirely from `GeminiGenerationConfig`.

---

### 4i. Duplicated test helpers across test targets

**`LockedData` actor:**
- `Tests/ProviderTests/OpenAIProviderTests.swift:114-124`
- `Tests/ProviderTests/GeminiProviderTests.swift:80-90`

**Fix:** Create `Tests/ProviderTests/TestUtilities.swift` with a shared `LockedData` actor.

**`InMemoryAppStateStore` class:**
- `Tests/UITests/SettingsViewTests.swift`
- `Tests/UITests/MenuBarViewModelTests.swift`

**Fix:** Create `Tests/UITests/TestUtilities.swift` with a shared `InMemoryAppStateStore`.

---

## 5. Visibility / Access Control

| # | File | Line | Symbol | Current | Fix |
|---|------|------|--------|---------|-----|
| 1 | `Inference/ModelRuntime.swift` | 241 | `prepareForModelSwitch(to:)` | `public` | Change to `private`. Only called internally at line 690. |
| 2 | `Inference/ModelRuntime.swift` | 354 | `pendingQueueDepth()` | `private` | Change to `public` (or `package`) so `MLXService` can expose it via `queueDepth()`. Required for bug fix 1a. |
| 3 | `ServerCore/OpenAIHandler.swift` | 123 | `handleChatCompletionStreamTestable(...)` | `public` | Gate with `#if DEBUG` — this is a test-only method that pollutes the production API. |
| 4 | `ServerCore/OpenAIHandler.swift` | 23 | `handleChatCompletion(body:priority:)` | `public` | Gate with `#if DEBUG` or remove entirely and update tests to use `handleChatCompletionWithHeaders`. |

**Re-review notes:**
- Row 2 is stale: `ModelRuntime.pendingQueueDepth()` is already `public`.
- Rows 3-4: I disagree with `#if DEBUG` gating as the default remedy. These are `public` methods in a public module today, so changing them behind a build-configuration gate changes the shipped API surface. If the goal is to reduce visibility, that should be an explicit access-control decision rather than a test-only compile-time carveout.
- Row 1 (`prepareForModelSwitch` public → private): **confirmed**. The method is called only at `ModelRuntime.swift:690` (internally, inside `loadContainer`). `ModelRuntimeTests.swift:87-90` calls it directly via `@testable import`, which would continue to work if the access level were reduced to `internal`.
- **New item (Row 5):** `ModelRuntime.mapOpenAIChatToMLX` is `public` but is only ever called internally within `ModelRuntime` and from `@testable import` in tests (`ModelRuntimeTests`, `PrefillDecodeSplitTests`). Consider reducing to `internal`.

---

## 6. Test Cleanup

### 6a. Remove `OptimizationAssessmentTests.swift` entirely

**File:** `Tests/InferenceTests/OptimizationAssessmentTests.swift`

**Problem:** These 2 tests read source code files from disk and assert specific strings exist. This is an anti-pattern — tests break on any refactoring even if behavior is preserved. The behavior they try to verify is already tested by actual behavioral tests (`StreamAccumulatorTests`, `RuntimeConfigTests`).

**Fix:** Delete the file.

> Re-review note: More broadly, I disagree with the blanket "remove overlapping tests" framing used in Sections 6b-6d. Some duplication across pure unit tests and broader harness/integration-style tests is intentional and valuable; overlap alone is not enough evidence to delete tests.

> **Confirmed (second pass):** File read; 22 lines total, 2 tests. Both tests use `String(contentsOfFile:)` to read `.swift` source files and assert presence of hard-coded string literals. These will silently fail if the test suite is run from a path other than the project root. The delete recommendation stands.

---

### 6b. Reduce `MLXGenerationEngineTests.swift` to 0 tests (remove file)

**File:** `Tests/InferenceTests/MLXGenerationEngineTests.swift`

**Problem:** All 4 tests are redundant:
- `emptyCacheOffset` — subset of `PrefillDecodeSplitTests.EffectiveCacheOffsetTests`
- `hybridCacheOffset` — subset of `PrefillDecodeSplitTests.EffectiveCacheOffsetTests`
- `twoPhasePrefillDecision` — subset of `PrefillDecodeSplitTests.TwoPhasePrefillDecisionTests` (4 vs 11 cases)
- `signposterIntervalRoundtrip` — tests OSLog infrastructure, not business logic

**Fix:** Delete the file.

> **Confirmed (second pass):** File read; 79 lines, 4 tests. The overlap is accurate as described. The `signposterIntervalRoundtrip` test (lines 73-78) does confirm that `signposter` (from `InferenceLogger`) is importable and produces valid state objects, but this has zero diagnostic value — it would only fail if the OSLog framework itself were broken.

---

### 6c. Reduce `KVCacheStoreTests.swift` overlap with `PrefillDecodeSplitTests`

**File:** `Tests/InferenceTests/KVCacheStoreTests.swift`

**Problem:** ~70% of tests overlap with more comprehensive tests in `PrefillDecodeSplitTests.swift`.

**Tests to keep (unique):**
- `invalidatesOnModelChange`
- `getCacheReturnsIsolatedCopy`
- `prefixCacheLifecycle`

**Tests to remove (superseded by PrefillDecodeSplitTests):**
- `putAndGetHotCache` → `PrefillDecodeSplitTests.putSizedThenHasSession`
- `ensureBudgetEvictsLRU` → `PrefillDecodeSplitTests.ensureBudgetEvictsUntilFit`
- `invalidateModelRemovesSessions` → `PrefillDecodeSplitTests.invalidateModelSelectivelyRemoves`
- `clearAllResetsHotBytes` → `PrefillDecodeSplitTests.clearAllRemovesAll`
- `prefixKeyDiffers` → `PrefillDecodeSplitTests.prefixKeyContainsModelAndHash` / `prefixKeyDiffersAcrossModels`
- `computeBudgetFloor` → `PrefillDecodeSplitTests.computeBudgetFloor`
- `validCacheRecognizesHybrid` → `PrefillDecodeSplitTests.isValidCacheAcceptsHybrid`
- `deepCopyCacheClonesKVCacheSimple` → `PrefillDecodeSplitTests.kvCacheSimpleCopyIsNotSameInstance`
- `deepCopyCacheClonesMambaCache` → `PrefillDecodeSplitTests.mambaCacheCopyIsNotSameInstance`

> **Confirmed (second pass):** Both files read in full. The overlap mapping is accurate. Note: `KVCacheStoreTests.clearAllResetsState` (line 77) verifies that `totalHotBytes == 0` *and* that specific sessions become unreachable after `clearAll()` — `PrefillDecodeSplitTests.clearAllRemovesAll` only checks session reachability (via `_testHasSession`), not `totalHotBytes`. This distinction makes the plan's "superseded" claim partially inaccurate for this one case — the `totalHotBytes` assertion is unique to `KVCacheStoreTests` and worth keeping.
>
> Recommendation: keep `clearAllResetsState` (or its `totalHotBytes` assertion) and trim the rest of the listed removals.

---

### 6d. Remove overlapping tests from `ModelRuntimeTests.swift`

**File:** `Tests/InferenceTests/ModelRuntimeTests.swift`

**Tests to remove (superseded by PrefillDecodeSplitTests):**
- `prefixHashStability` → `PrefillDecodeSplitTests.PrefixHashPropertiesTests` (8 tests, more thorough)
- `mapOpenAIChatToMLX` → `PrefillDecodeSplitTests.ChatTranscriptMappingTests` (8 tests, more thorough)

**Tests to keep (unique):**
- `cacheLimitForLoad`
- `prepareForModelSwitch`
- `isVisionModel`

> **Confirmed (second pass):** `ModelRuntimeTests.swift` read in full (93 lines, 6 tests). The overlap mapping is accurate. However, `ModelRuntimeTests.chatMappingPreservesToolTranscript` (lines 53-71) verifies tool-call markers in the transcript (`<tool_calls>`, `lookup_weather`, `<tool_call_id>call-1</tool_call_id>`) — `PrefillDecodeSplitTests.ChatTranscriptMappingTests` includes `toolCallIdEmbeddedInContent` (line 1021) but does NOT test the `<tool_calls>` block or function name embedding for the assistant role. This test is unique and should be kept.
>
> Revised "tests to keep" list: `cacheLimitForLoad`, `prepareForModelSwitch`, `isVisionModel` (×2 variants), `chatMappingPreservesToolTranscript`.

---

### 6e. Fix `ModelInfoTests.swift` to use `JSONCoding`

**File:** `Tests/ModelTests/ModelInfoTests.swift`

**Problem:** Uses `Foundation.JSONEncoder`/`JSONDecoder` instead of `JSONCoding`, violating AGENTS.md code style.

**Fix:** Replace:
```swift
let data = try JSONEncoder().encode(info)
let decoded = try JSONDecoder().decode(ModelInfo.self, from: data)
```
With:
```swift
let data = try JSONCoding.encode(info)
let decoded = try JSONCoding.decode(ModelInfo.self, from: data)
```

---

### 6f. Remove or update `MockModelService.swift`

**File:** `Tests/InferenceTests/MockModelService.swift`

**Problem:** This mock may be incomplete — it doesn't implement `queueDepth()`, `activeSlotCount()`, or the priority-aware `completeChat(request:priority:)` / `streamChat(request:priority:)` methods. If no test file in `InferenceTests` actually uses it, it's dead code.

**Fix:** Check if any test references `MockModelService`. If not, delete the file. If yes, add the missing protocol methods.

> Re-review note: The "incomplete mock" rationale is stale. `ModelService` already provides default implementations for `queueDepth()`, `activeSlotCount()`, and the priority-aware overloads, so those missing methods are not currently a conformance bug. This may still be dead code if unused, but not for the reason stated.

> **Confirmed dead (second pass):** No test file in any target imports or references `MockModelService`. The only occurrence is the definition itself in `Tests/InferenceTests/MockModelService.swift`. Delete the file.

---

### 6g. Consider merging overlapping Scheduler tests

**Files:**
- `Tests/InferenceTests/SchedulerTests.swift` — `SchedulerEphemeralSessionTests`
- `Tests/InferenceTests/PrefillDecodeSplitTests.swift` — `SnapshotSelectionTests`, `SchedulerParameterPropagationTests`

**Overlapping tests:**
- `statelessRequestGetsEphemeralSessionId` ↔ `statelessRequestGetsEphemeralId`
- `concurrentStatelessRequestsGetDistinctSessionIds` ↔ `concurrentStatelessRequestsGetDistinctIds`
- `explicitCallerSessionIdPassesThrough` ↔ `explicitSessionIdIsPreserved`

**Note:** These are complementary (different backends/harnesses), so they can remain. Document the overlap with a comment if keeping both.

> **Confirmed (second pass):** `SchedulerTests.swift` and `PrefillDecodeSplitTests.swift` both read in full. The overlap is real but the backends are genuinely different: `SchedulerTests` uses `SessionSpyBackend` (blocks until released, enabling precise lifecycle assertions like `ephemeralSessionIdCleanedUpAfterNormalCompletion` and `ephemeralKVCacheEntryInvalidatedAfterCompletion`), while `PrefillDecodeSplitTests` uses `ParameterCapturingBackend` and `RecordingBackend` (record parameters for inspection). The lifecycle tests in `SchedulerTests` (`ephemeralSessionIds dict is empty after slot completes normally`, `ephemeral KV cache entry is invalidated after slot completes`) have no equivalent in `PrefillDecodeSplitTests` and must not be removed. The recommendation to keep both with a clarifying comment is correct.

---

### 6h. `LockedData` and `InMemoryAppStateStore` duplicated across test targets

**`LockedData` actor:**
- `Tests/ProviderTests/OpenAIProviderTests.swift:114-124`
- `Tests/ProviderTests/GeminiProviderTests.swift:80-90`

**`InMemoryAppStateStore` class:**
- `Tests/UITests/SettingsViewTests.swift:179-192`
- `Tests/UITests/MenuBarViewModelTests.swift:250-263`

> **Confirmed (second pass):** Both duplications verified by reading all four files. The two `LockedData` definitions are byte-for-byte identical (both `private actor` wrapping `Data?`). The two `InMemoryAppStateStore` definitions are also identical (both `private final class` conforming to `AppStateStore`). The existing plan item 4i already captures this; this note confirms accuracy.

---

## 7. Execution Order

Execute in this order to minimize risk:

> Re-review note: I would not execute this plan verbatim. Phase 1 items `1a`, `1b`, `1c`, and `1e` are the highest-confidence changes; several later dead-code / visibility / test-cleanup items are either stale, false positives, or policy calls that should be pruned first.

> **Revised execution guidance (second pass):**
>
> **Do now (high-confidence, no side effects):**
> - 1b: Forward priority in cache-miss retry
> - 1c: Sort providers in `ModelServiceRouter`
> - 6a: Delete `OptimizationAssessmentTests.swift`
> - 6b: Delete `MLXGenerationEngineTests.swift`
> - 6f: Delete `MockModelService.swift`
> - 6e: Update `ModelInfoTests.swift` to use `JSONCoding`
> - Dead code items 1–4, 6, 14–16, 23–29 (confirmed dead, no API impact)
> - Dead code items 19–20 (confirmed dead; correct file path: `Sources/Providers/ProviderError.swift`)
> - Dead code item 30 (confirmed dead; correct file path: `Sources/LLMServerUI/WindowManager.swift`)
> - Unused imports 1–11 (low risk; verify each with `swift build` after)
>
> **Decide first (requires API or behavioral decision):**
> - 1a: Fix `MLXService` scheduler metrics — requires extending `ModelRuntimeServing` protocol or changing the runtime property type
> - 1e: Anthropic tools/toolChoice handling — choose Option A or B
> - 1d: Gemini transport default — decide whether to align with OpenAI pooled session
> - Dead code items 7–13 (Anthropic Codable types) — wire-model policy call
> - Dead code items 21–22 (OpenAIHandler public API) — API-surface decision
> - Visibility rows 3–4 (`#if DEBUG` gating) — API-surface decision
>
> **Do last (trim redundant tests — verify no unique assertions are lost):**
> - 6c: Trim `KVCacheStoreTests.swift` (keep `clearAllResetsState`)
> - 6d: Trim `ModelRuntimeTests.swift` (keep `chatMappingPreservesToolTranscript`)
> - 6g: Add overlap comment to Scheduler tests
> - 4i: Extract shared `LockedData` and `InMemoryAppStateStore` test helpers

### Phase 1: Fix functional bugs
- [ ] 1a. Add `queueDepth()` and `activeSlotCount()` to `MLXService`
- [ ] 1b. Forward priority in `ModelRuntime` cache-miss retry
- [ ] 1c. Sort providers by name length in `ModelServiceRouter`
- [ ] 1d. Align `GeminiProvider` transport default with `OpenAIProvider`
- [ ] 1e. Handle or reject Anthropic `tools`/`toolChoice`/`topK`
- [ ] Run `swift build && swift test`

### Phase 2: Remove dead code
- [ ] Remove all 30 items from Section 2
- [ ] Run `swift build && swift test`

### Phase 3: Remove unused imports
- [ ] Remove all 23 unused imports from Section 3
- [ ] Run `swift build && swift test`

### Phase 4: Extract duplicates
- [ ] 4a. Extract shared `CacheBox`
- [ ] 4b. Extract shared `errorJSON` helper
- [ ] 4c. Extract shared HTTP response writer
- [ ] 4d. Extract request-building helpers in providers
- [ ] 4e. Remove redundant `GeminiStreamChunk`
- [ ] 4f. Move `HTTPTransport` to own file
- [ ] 4g. Deduplicate `MCPHandler` instantiation
- [ ] 4h. Remove no-op `GeminiGenerationConfig.CodingKeys`
- [ ] 4i. Extract shared test helpers
- [ ] Run `swift build && swift test`

### Phase 5: Fix visibility
- [ ] Make `prepareForModelSwitch` private
- [ ] Make `pendingQueueDepth` public
- [ ] Gate test-only methods with `#if DEBUG`
- [ ] Run `swift build && swift test`

### Phase 6: Clean up tests
- [ ] Delete `OptimizationAssessmentTests.swift`
- [ ] Delete `MLXGenerationEngineTests.swift`
- [ ] Trim `KVCacheStoreTests.swift` to unique tests only
- [ ] Trim `ModelRuntimeTests.swift` to unique tests only
- [ ] Fix `ModelInfoTests.swift` to use `JSONCoding`
- [ ] Remove or update `MockModelService.swift`
- [ ] Run `swift build && swift test`

### Phase 7: Final verification
- [ ] `swift build` — zero errors, zero warnings
- [ ] `swift test` — zero failures
- [ ] Verify no new dead code introduced
