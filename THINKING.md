# Thinking / Reasoning Streaming Implementation Plan

> Step-by-step, TDD-first execution plan for adding reasoning/thinking-aware streaming to `llmserverplus`.
> This document has been reconciled against the current `llmserverplus` codebase and the sibling iOS app at `../llmservercontrol`.
> No code changes are implied by this document alone.

---

## Goal

Implement backend support for reasoning/thinking-aware streaming so that:

- local MLX inference can distinguish reasoning text from final answer text
- reasoning markers split across token or SSE boundaries are handled correctly
- provider-backed models can normalize structured reasoning when available
- inline tagged reasoning works without model-specific hardcoding
- existing OpenAI-compatible behavior remains backward compatible by default
- `llmservercontrol` can evolve from its current client-side tag parsing to a cleaner backend-supported reasoning/result contract

---

## Current Backend Reality

The plan must start from the code that exists today, not from the pre-refactor state.

### Local inference and runtime

Current local runtime event model:

```swift
public enum ModelRuntimeEvent: Sendable, Equatable {
    case tokens(String)
    case toolInvocation(name: String, argsJSON: String)
}
```

Relevant files:

- `Sources/Inference/GenerationTypes.swift`
- `Sources/Inference/StreamAccumulator.swift`
- `Sources/Inference/ToolDetection.swift`
- `Sources/Inference/ModelRuntime.swift`
- `Sources/Inference/MLXService.swift`

Important current facts:

- `StreamAccumulator` still emits only `.tokens` and `.toolInvocation`
- tool-call parsing is already incremental and handles JSON plus XML-like formats
- `GenerationBackend.generate(...)` already returns `AsyncThrowingStream<ModelRuntimeEvent, Error>`
- `ModelRuntime.scheduleGeneration(...)` already operates on `ModelRuntimeEvent`
- `ModelRuntimeServing` still flattens streaming to `AsyncThrowingStream<String, Error>` via `streamWithTools(...)`
- non-streaming local completions still accumulate all emitted text as final assistant content

### Current refactor state that changes the plan

The older assumptions about singletons and helper extraction are no longer accurate.

Current seams already in place:

- `StreamAccumulator` defaults to `NullInferenceProgress()` rather than `InferenceProgressManager.shared`
- `ModelRuntime` accepts `progressTracker` injection
- `MLXService` accepts both `progressTracker` and `diskCoordinator`
- `KVCacheStore` accepts `diskCoordinator`
- provider SSE parsing already uses `SSELineParser`
- Anthropic/Gemini request/response mapping already uses dedicated format mappers

Relevant files:

- `Sources/Inference/NullInferenceProgress.swift`
- `Sources/Inference/StreamAccumulator.swift`
- `Sources/Inference/ModelRuntime.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/Providers/OpenAIProvider.swift`
- `Sources/Providers/AnthropicProvider.swift`
- `Sources/Providers/GeminiProvider.swift`

Implication:

- `THINKING.md` must treat these as existing foundations, not future work

### Provider layer

Current provider behavior remains reasoning-unaware.

Current facts:

- `OpenAIProvider.streamChat(...)` forwards OpenAI-compatible chunks as-is
- `AnthropicProvider.streamChat(...)` converts text deltas to `OpenAIModels.Delta(content:)`
- `GeminiProvider.streamChat(...)` extracts text into `OpenAIModels.Delta(content:)`
- `OpenAIModels.Delta` only contains `role`, `content`, and `toolCalls`

Relevant files:

- `Sources/Providers/OpenAIProvider.swift`
- `Sources/Providers/AnthropicProvider.swift`
- `Sources/Providers/GeminiProvider.swift`
- `Sources/LLMServerModels/OpenAIModels.swift`

There is currently no first-class reasoning field or reasoning event in the provider-facing public chunk model.

### Existing tests and helper seams

Current test seams that should be extended rather than replaced:

- `Tests/InferenceTests/StreamAccumulatorTests.swift`
- `Tests/ProviderTests/SSELineParserTests.swift`
- `Tests/ProviderTests/OpenAIProviderTests.swift`
- `Tests/ProviderTests/AnthropicProviderTests.swift`
- `Tests/ProviderTests/GeminiProviderTests.swift`
- `Tests/ProviderTests/AnthropicFormatMapperTests.swift`
- `Tests/ProviderTests/GeminiFormatMapperTests.swift`

Implication:

- new reasoning work should build on these existing test targets and helper types

---

## Current `llmservercontrol` Reality

The sibling iOS app is important because it already has UI behavior for separate thinking and result bubbles.

Relevant files:

- `../llmservercontrol/LLMServerControl/ViewModels/ChatViewModel.swift`
- `../llmservercontrol/LLMServerControl/Views/Chat/ChatPlaygroundView.swift`
- `../llmservercontrol/LLMServerControl/Models/APIModels.swift`
- `../llmservercontrol/LLMServerControl/Services/APIClient.swift`
- `../llmservercontrol/LLMServerControlTests/Unit/ChatViewModelTests.swift`

### What the app currently does

The current app contract is:

- it streams one accumulated assistant string via `streamingContent`
- it only reads `delta.content` from OpenAI-compatible chunks
- it does not decode a separate reasoning field
- it renders separate bubbles by parsing the accumulated string client-side

Current UI extraction behavior in `ChatPlaygroundView.swift`:

- thinking bubble is extracted from `<think>...</think>`
- fallback behavior exists for the current backend bug where only `</think>` survives in the accumulated content
- result bubble is everything after `</think>`

Important limitation:

- the current app only knows about `<think>`, not `<thinking>`

Implication:

- if the backend changes default `/chat/completions` streaming semantics too early, the existing iOS thinking bubble will break
- if the backend emits `<thinking>` in the compatibility path, the current iOS app will not recognize it

### Planning consequence

The backend plan must explicitly support a migration sequence:

1. keep existing default compatibility behavior working for `llmservercontrol`
2. add a richer backend reasoning-aware path
3. finalize and ship the backend reasoning-aware path
4. update `llmservercontrol` to consume structured reasoning/result semantics
5. only then consider reducing compatibility fallback behavior on the default path

---

## Design Decisions For This Plan

These defaults keep the plan aligned with both the current backend and the current iOS UI.

1. Supported inline reasoning tags are allowlisted, not arbitrary.
2. Internal allowlist starts with `think` and `thinking`.
3. Unknown tags remain ordinary answer content.
4. Internal normalized reasoning events strip raw tags.
5. Non-streaming responses exclude reasoning from final assistant text.
6. Tool-call detection wins over reasoning segmentation for valid tool blocks.
7. Provider-native structured reasoning is preferred over reparsing flattened text.
8. Default public OpenAI-compatible streaming must remain backward compatible.
9. Until `llmservercontrol` is migrated, existing `/chat/completions` compatibility behavior must continue to support its current single-string accumulation model.
10. If a compatibility-tagged merged stream must be generated intentionally, canonicalize to `<think>...</think>` rather than `<thinking>...</thinking>` because the current iOS app only parses `<think>`.

---

## Intended End-State Architecture

Land this incrementally.

### Internal local runtime events

Recommended additive shape:

```swift
public enum ModelRuntimeEvent: Sendable, Equatable {
    case tokens(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
}
```

### Shared reasoning parser

Recommended internal parser output:

```swift
enum ReasoningSegment: Equatable {
    case content(String)
    case reasoning(String)
}
```

### Shared semantic stream model

After the local path is stable:

```swift
public enum NormalizedStreamEvent: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    case finish(reason: String?)
}
```

Why this is still the right end state:

- the backend needs first-class reasoning semantics locally
- providers need a common target once reasoning normalization exists
- the app should eventually consume separated reasoning/result semantics rather than reparsing text

---

## TDD Rules

Every phase must follow this exact sequence:

1. **Red**: add or update tests that fail for the targeted behavior.
2. **Green**: make the smallest production change that makes those tests pass.
3. **Refactor**: clean up code while keeping tests green.
4. **Regression gate**: run full verification before moving to the next phase.

Mandatory regression gate after every phase:

```bash
swift build
swift test
```

Do not continue to the next phase if either command fails.

---

## App Alignment

The sibling iOS/iPadOS app plan lives at:

- `../llmservercontrol/CHAT-IMPROVEMENT.md`

Backend-first sequencing for this project is:

- complete the backend work in this document first
- preserve the current default compatibility path throughout backend implementation
- finalize and ship the reasoning-aware app-facing backend contract
- only then begin the `llmservercontrol` migration plan

This means the app plan is downstream of this document, not parallel to it.

If these two documents ever disagree, update both together.

---

## Phase 0 - Re-baseline Tests Against The Current Refactored Code

Purpose:

- lock current behavior against the current post-refactor codebase
- prevent the reasoning work from accidentally regressing recent cleanup/refactor changes

### Red

Expand coverage for the current code as it exists now.

Backend tests to strengthen:

- `Tests/InferenceTests/StreamAccumulatorTests.swift`
- `Tests/ProviderTests/OpenAIProviderTests.swift`
- `Tests/ProviderTests/AnthropicProviderTests.swift`
- `Tests/ProviderTests/GeminiProviderTests.swift`
- `Tests/ProviderTests/SSELineParserTests.swift`

At minimum, lock down:

- plain token emission
- stop-sequence behavior
- incomplete UTF-8 handling
- JSON tool-call detection
- XML tool-call detection
- masked tool block behavior
- provider SSE line parsing
- provider streaming chunk passthrough behavior as it exists today

### Green

- only fix unrelated breakage if the new test coverage reveals an existing mismatch
- do not add reasoning behavior yet

### Refactor

- consolidate shared test helpers where helpful
- keep production behavior unchanged

### Exit criteria

- current local and provider streaming behavior is explicitly documented by tests
- recent refactor seams are covered enough to safely build on them

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 1 - Define And Test Reasoning Detection In Isolation

Purpose:

- define the actual reasoning segmentation contract before changing runtime behavior

### Red

Add `Tests/InferenceTests/ReasoningDetectionTests.swift` with failing tests for:

- `<think>Hello</think>` in one fragment
- `<think>` split across fragments
- `</think>` split across fragments
- `<thinking>Hello</thinking>`
- answer text before reasoning
- answer text after reasoning
- multiple reasoning blocks in one stream
- unknown tags like `<summary>` treated as normal content
- incomplete open tag at EOF
- incomplete close tag at EOF
- malformed tag sequences

Recommended fallback behavior:

- malformed or incomplete reasoning markup flushes as ordinary content, not dropped output

### Green

Implement `Sources/Inference/ReasoningDetection.swift` as the smallest incremental parser that passes those tests.

Constraints:

- allowlisted tags only
- incremental state machine
- small rolling buffer
- no full XML parser
- no full-buffer regex rescans

### Refactor

- tighten buffer logic
- eliminate duplicated parser branches
- preserve green tests

### Exit criteria

- `ReasoningDetection` exists and is independently tested
- split opening and closing tags are handled correctly
- reasoning tags are stripped from emitted segments

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 2 - Extend `ModelRuntimeEvent` First

Purpose:

- fix the event-model gap before integrating reasoning into `StreamAccumulator`

This ordering matters because `StreamAccumulator` cannot emit `.reasoning(...)` until the event enum supports it.

### Red

Add failing tests for code paths that switch over `ModelRuntimeEvent`, including:

- equality and event matching expectations in tests
- runtime consumers that currently assume only `.tokens` and `.toolInvocation`

### Green

Update `Sources/Inference/GenerationTypes.swift`:

- add `case reasoning(String)` to `ModelRuntimeEvent`

Update only the minimal affected tests and switches.

### Refactor

- simplify affected switch statements where useful
- do not rename `.tokens` in this phase

### Exit criteria

- reasoning is now a first-class local runtime event type
- all current local consumers still compile and pass tests

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 3 - Integrate Reasoning Detection Into `StreamAccumulator`

Purpose:

- make local token streaming reasoning-aware while preserving current tool semantics

### Red

Add failing tests to `Tests/InferenceTests/StreamAccumulatorTests.swift` for:

- `<think>reasoning</think>` emits `.reasoning(...)`, not raw tagged `.tokens(...)`
- `<thinking>reasoning</thinking>` emits `.reasoning(...)`
- normal content before and after a reasoning block remains `.tokens(...)`
- multiple reasoning blocks preserve order
- malformed/incomplete reasoning blocks do not lose surrounding answer text
- reasoning-like tags inside valid tool-call blocks do not escape separately
- reasoning text elsewhere does not break tool-call detection

### Green

Integrate `ReasoningDetection` into `StreamAccumulator`.

Required behavior:

- decoded text that is not part of a valid tool block flows through `ReasoningDetection`
- answer text emits as `.tokens(String)`
- reasoning text emits as `.reasoning(String)`
- tool invocation detection remains authoritative when a valid tool block is present

### Refactor

- keep the hot path incremental and tight
- avoid broad rewrites of unrelated stop/tool logic

### Exit criteria

- `StreamAccumulator` emits reasoning events for allowlisted inline tags
- no raw reasoning tags leak into answer token events
- existing tool-call cases still pass

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 4 - Add A Richer Local Streaming API Without Breaking Flat Streaming

Purpose:

- expose local runtime semantics without forcing all callers to flatten them immediately

Important current-code reality:

- the backend already has event-based generation internally via `GenerationBackend.generate(...)` and `ModelRuntime.scheduleGeneration(...)`
- the missing seam is protocol and consumer exposure, not a whole new runtime mechanism

### Red

Add failing tests for a richer runtime stream path that preserves:

- answer content events
- reasoning events
- tool invocation events

### Green

Add an internal richer stream API on `ModelRuntimeServing` and `ModelRuntime`.

Recommended staged signature:

```swift
func streamEventsWithTools(...) async throws -> AsyncThrowingStream<ModelRuntimeEvent, Error>
```

Then:

- keep `streamWithTools(...) -> AsyncThrowingStream<String, Error>` as a compatibility adapter
- implement it as a thin flattening layer over the richer event stream

### Refactor

- minimize duplication between event-stream and string-stream implementations
- keep the compatibility wrapper thin

### Exit criteria

- there is a local internal stream path that preserves reasoning vs answer semantics
- the existing flat-string path still works unchanged for current consumers

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 5 - Update Non-Streaming Local Completion Behavior

Purpose:

- stop reasoning from leaking into final non-streaming assistant messages

### Red

Add failing tests for `ModelRuntime.respondWithTools` and `MLXService.completeChat` covering:

- reasoning plus answer yields only answer in final non-streaming content
- reasoning-only output yields empty final text or the documented fallback
- tool invocation behavior remains unchanged

### Green

Update `ModelRuntime.respondWithTools` to:

- accumulate `.tokens(...)`
- ignore `.reasoning(...)`
- still throw on `.toolInvocation(...)`

Review `MLXService.completeChat` to ensure reasoning is not reintroduced into final assistant content.

### Refactor

- keep reasoning filtering centralized and obvious

### Exit criteria

- non-streaming completions exclude reasoning by default
- tool invocation semantics remain intact

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 6 - Introduce `NormalizedStreamEvent`

Purpose:

- create a single semantic stream model that both local and provider streaming can target

### Red

Add failing unit tests for:

- local `.tokens` maps to `.content`
- local `.reasoning` maps to `.reasoning`
- local `.toolInvocation` maps correctly
- finish reasons can be represented where applicable

### Green

Add:

- `Sources/LLMServerModels/NormalizedStreamEvent.swift`

Recommended shape:

```swift
public enum NormalizedStreamEvent: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    case finish(reason: String?)
}
```

Add local mappers from `ModelRuntimeEvent` into `NormalizedStreamEvent`.

### Refactor

- keep mapping logic out of handlers where possible
- prefer dedicated mapping helpers

### Exit criteria

- the codebase has one shared semantic stream representation
- the local inference path can project into it

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 7 - Provider Investigation And Test Harness Against Current Provider Seams

Purpose:

- learn actual provider-native reasoning shapes before implementing provider normalization
- align the plan with the existing provider refactors already in the codebase

### Red

Add or extend tests in the existing provider test targets:

- `Tests/ProviderTests/OpenAIProviderTests.swift`
- `Tests/ProviderTests/AnthropicProviderTests.swift`
- `Tests/ProviderTests/GeminiProviderTests.swift`
- `Tests/ProviderTests/AnthropicFormatMapperTests.swift`
- `Tests/ProviderTests/GeminiFormatMapperTests.swift`

If needed, extend fixtures around the existing shared seams:

- `SSELineParser`
- `AnthropicFormatMapper`
- `GeminiFormatMapper`

Add fixtures or failing placeholders for:

- plain content deltas
- finish deltas
- potential provider-native reasoning field or block
- fallback tagged reasoning text in provider content

### Green

Do the provider-shape investigation and encode the observed shapes into tests before large provider refactors.

Expected outputs of this phase:

- provider fixtures showing real or representative reasoning-bearing payloads
- tests that clearly document what each provider exposes or does not expose

### Refactor

- consolidate shared provider stream-fixture helpers if useful

### Exit criteria

- provider reasoning-bearing payload shapes are represented in tests
- later provider normalization no longer depends on guesswork

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 8 - Normalize Provider-Native Reasoning

Purpose:

- extend reasoning-aware semantics beyond local inference

### Red

Enable failing provider tests for:

- structured provider-native reasoning mapped to semantic reasoning events
- tagged reasoning text handled through shared segmentation where appropriate
- plain content still mapped correctly
- finish reasons preserved
- no regression in tool-call-related behavior

### Green

Implement provider normalization with these rules:

- if the provider exposes structured reasoning separately, map it directly to semantic reasoning events
- if the provider only emits text, preserve it and optionally run it through shared reasoning segmentation at the correct layer
- do not duplicate balanced-tag parsing inside every provider

Recommended implementation target:

- provider-specific adapters map into `NormalizedStreamEvent`

### Refactor

- centralize shared provider-normalization helpers where justified
- keep provider files focused on protocol translation, not generic parsing logic

### Exit criteria

- supported providers with real reasoning payloads can normalize reasoning semantically
- providers without structured reasoning remain correct and backward compatible

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 9 - Add Backend Compatibility Strategy For The Existing iOS App

Purpose:

- keep `../llmservercontrol` working while the richer reasoning model is introduced

This phase is required because the current iOS app still expects:

- a single accumulated assistant string
- `delta.content` only
- `<think>...</think>` parsing in the UI

### Red

Add backend integration tests documenting the current compatibility contract for the existing `/chat/completions` path.

At minimum, cover:

- the default public OpenAI-compatible path still yields a valid `delta.content` stream consumable by the current app
- current tool-call behavior remains intact
- no breaking payload-shape changes are introduced for existing clients

### Green

Implement and document the compatibility strategy.

Recommended default strategy:

- keep the default `/chat/completions` contract backward compatible
- do not require `llmservercontrol` to understand a new reasoning field immediately
- do not silently switch the default public stream to separated reasoning/result fields

If the backend must offer a merged compatibility form intentionally:

- canonicalize to `<think>...</think>` for the compatibility path
- do not emit `<thinking>` in the compatibility path until the app is updated

### Refactor

- isolate compatibility behavior behind a thin adapter, not deep in local inference code

### Exit criteria

- the current iOS app can continue functioning on the default path during migration
- backend compatibility behavior is explicit, not accidental

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 10 - Plan The `llmservercontrol` Migration Path

Purpose:

- make sure backend work leads cleanly to a better UI contract for thinking and result bubbles

This phase is planning and contract design, not code changes in the sibling repo.

### Red

Add planning tasks and future test targets for `../llmservercontrol` based on the current code:

- `ChatViewModel` currently stores one `streamingContent` string
- `APIModels.Delta` currently decodes only `role` and `content`
- `MessageBubble` currently reparses `<think>` tags in the view layer

Future app test targets to update later:

- `LLMServerControlTests/Unit/ChatViewModelTests.swift`
- `LLMServerControlTests/UI/ChatPlaygroundUITests.swift`

### Green

Document the intended app migration sequence:

1. complete backend reasoning-aware implementation and compatibility coverage
2. ship the backend app-facing path
3. update the app API models to decode structured reasoning if chosen
4. split `streamingContent` into separate reasoning/result state in `ChatViewModel`
5. stop reparsing raw tags in `MessageBubble`
6. keep the old compatibility path until the app ships on the new contract

Mirror this sequencing in `../llmservercontrol/CHAT-IMPROVEMENT.md`.

### Refactor

- keep the migration notes precise and minimal

### Exit criteria

- the backend plan is aligned with the real UI implementation of thinking and result bubbles
- the migration order is explicit and low risk

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 11 - Expose A Reasoning-Aware App-Facing Path

Purpose:

- let the app consume reasoning semantics directly once migration begins

### Red

Add failing integration tests for the chosen app-facing path.

Recommended default path:

- internal app-facing endpoint or explicit opt-in stream mode

Tests must cover:

- local reasoning split across fragments is reconstructed correctly
- answer text remains separate from reasoning text
- tool invocation still works
- provider-native reasoning arrives as reasoning when supported
- the default public OpenAI-compatible path remains unchanged

### Green

Implement the chosen app-facing contract.

Recommended order of preference:

1. internal app-facing stream API or endpoint
2. explicit opt-in request flag on an existing endpoint
3. non-standard reasoning extension fields on default public chunks

Recommendation:

- use an internal or opt-in path, not a silent default payload change

### Refactor

- keep public compatibility adapters thin
- do not let app/UI concerns leak deep into inference code

### Exit criteria

- there is a backend-supported reasoning-aware path for app consumers
- default public clients remain backward compatible

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 12 - Public Compatibility And Documentation Pass

Purpose:

- make the final backend behavior explicit and documented

### Red

Add failing integration/API tests if the new app-facing or opt-in reasoning mode affects routing or payloads.

### Green

Update compatibility surfaces as needed:

- OpenAI-compatible streaming adapters
- Anthropic/Gemini compatibility adapters if applicable
- `API.md` for any new reasoning-aware app-facing or opt-in path that actually ships

Do not document unshipped behavior.

### Refactor

- simplify adapter code after behavior is fixed and tested

### Exit criteria

- final reasoning behavior is documented where appropriate
- default public protocol behavior remains explicit and stable

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 13 - Performance And Resilience Hardening

Purpose:

- make sure the feature is robust in edge cases and cheap enough in practice

### Red

Add tests or lightweight guardrails for:

- long plain-text streams
- long reasoning sections
- alternating answer/reasoning blocks
- malformed opening tags
- malformed closing tags
- partial tags at EOF
- unsupported tags
- reasoning-like text inside tool-call JSON
- reasoning-like text inside masked XML tool blocks

### Green

Optimize the parser or integration points only as needed to satisfy those tests without regressions.

### Refactor

- remove temporary instrumentation
- keep only useful performance guardrails

### Exit criteria

- reasoning detection is resilient to malformed input
- parser behavior remains incremental and efficient in practice

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Condensed Execution Order

1. Re-baseline tests against the current refactored backend.
2. Build and test `ReasoningDetection` in isolation.
3. Extend `ModelRuntimeEvent` with `.reasoning(String)`.
4. Integrate reasoning segmentation into `StreamAccumulator`.
5. Add a richer internal local streaming API preserving event semantics.
6. Exclude reasoning from default non-streaming final completions.
7. Introduce `NormalizedStreamEvent` and local mappers.
8. Add provider fixtures and tests describing real reasoning-bearing payloads.
9. Normalize provider-native reasoning into semantic stream events.
10. Add an explicit backend compatibility strategy for the current `llmservercontrol` app.
11. Document and prepare the `llmservercontrol` migration path.
12. Expose a reasoning-aware app-facing backend path.
13. Update compatibility adapters and docs.
14. Add resilience and performance guardrails.

---

## Definition Of Done

This work is done when all of the following are true:

- local streamed reasoning is segmented correctly even when tags split across chunk boundaries
- supported inline reasoning tags work without model-specific logic
- malformed reasoning tags do not silently drop content or corrupt the stream
- tool-call detection still passes all existing JSON/XML tool-call cases
- non-streaming default completions exclude reasoning text
- there is a richer internal semantic stream contract for local and provider-backed flows
- provider-native reasoning is normalized where supported and covered by tests
- the current `llmservercontrol` app remains compatible during migration
- there is a clear backend-supported path for future thinking/result bubble consistency in `llmservercontrol`
- default public OpenAI-compatible behavior remains backward compatible
- `swift build` succeeds
- `swift test` passes

---

## Agent Execution Handoff

This section is the backend-only execution sequence to hand to an implementation agent.

### Scope

- Work only in `llmserverplus`.
- Do not modify `../llmservercontrol` during this backend sequence.
- Preserve the current default `/chat/completions` compatibility path while implementing the richer reasoning-aware backend model.

### Mandatory Rules

1. Complete phases strictly in order.
2. Follow Red -> Green -> Refactor for every phase.
3. After every phase run:
   - `swift build`
   - `swift test`
4. Do not start app-facing contract changes until the local and provider semantic stream model is stable.
5. Do not break the default OpenAI-compatible stream shape used by current clients.
6. If a phase reveals a contract decision that is still ambiguous, stop and resolve it before continuing.

### Backend-Only Execution Sequence

1. Complete Phase 0.
   - Lock down current local and provider streaming behavior with tests.
   - Exit only when the current behavior is fully covered.

2. Complete Phase 1.
   - Add `ReasoningDetectionTests.swift`.
   - Implement `ReasoningDetection.swift` for allowlisted balanced tags.
   - Exit only when split-tag parsing works and malformed input is preserved as ordinary content.

3. Complete Phase 2.
   - Add `ModelRuntimeEvent.reasoning(String)`.
   - Update all affected switches and tests.

4. Complete Phase 3.
   - Integrate reasoning detection into `StreamAccumulator`.
   - Preserve tool-call precedence and all existing stop/tool behavior.

5. Complete Phase 4.
   - Add `streamEventsWithTools(...)`.
   - Keep `streamWithTools(...)` as a compatibility adapter.

6. Complete Phase 5.
   - Exclude reasoning from non-streaming final assistant text.
   - Keep tool invocation semantics unchanged.

7. Complete Phase 6.
   - Add `NormalizedStreamEvent`.
   - Add local mappers into that semantic model.

8. Complete Phase 7.
   - Add provider fixtures/tests that document actual reasoning-bearing payloads.
   - Do not implement provider normalization until the tests reflect the real provider shapes.

9. Complete Phase 8.
   - Normalize provider-native reasoning into semantic stream events where supported.
   - Keep providers without structured reasoning backward compatible.

10. Complete Phase 9.
    - Implement the backend compatibility strategy for the existing app/client behavior.
    - If a merged compatibility form is emitted intentionally, canonicalize to `<think>...</think>`.

11. Complete Phase 10.
    - Finalize the documented migration handoff for `../llmservercontrol`.
    - Do not change that app in this phase.

12. Complete Phase 11.
    - Ship the backend reasoning-aware app-facing path.
    - Keep the default public path backward compatible.

13. Complete Phase 12.
    - Update `API.md` for any actually shipped reasoning-aware path.
    - Keep documentation aligned to the real shipped behavior only.

14. Complete Phase 13.
    - Add resilience and lightweight performance guardrails.

### Stop Conditions

Stop and ask for clarification if any of the following occurs:

- a provider exposes multiple incompatible reasoning shapes and there is no clear preferred normalization
- the app-facing contract cannot be added without changing the default public protocol behavior
- a proposed compatibility adapter would require emitting non-standard payloads on the default path without an explicit opt-in/internal path

### Handoff To App Work

Only after all backend phases above are complete should an agent begin `../llmservercontrol/CHAT-IMPROVEMENT.md`.
