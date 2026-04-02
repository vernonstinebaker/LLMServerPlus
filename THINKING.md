# Thinking / Reasoning Streaming Implementation Plan

> Step-by-step, TDD-first execution plan for adding reasoning/thinking-aware streaming to `llmserverplus`.
> This document is intentionally implementation-oriented. Every phase is incremental, test-driven, and must keep the repo green before moving forward.

---

## Goal

Implement backend support for reasoning/thinking-aware streaming so that:

- local MLX inference can distinguish reasoning text from final answer text
- reasoning markers split across token or SSE boundaries are handled correctly
- provider-backed models can normalize structured reasoning when available
- inline tagged reasoning works without model-specific hardcoding
- existing OpenAI-compatible behavior remains backward compatible by default
- the app can consume a richer stream contract instead of reconstructing fragmented tags client-side

---

## Core Constraints

### Functional constraints

- Do not hardcode per-model logic for Qwen, GLM, or any other model family.
- Support allowlisted balanced reasoning tags such as `<think>...</think>` and `<thinking>...</thinking>`.
- Accommodate both:
  - inline XML-like tagged reasoning
  - structured JSON/provider-native reasoning fields or event types
- Preserve existing tool-call parsing behavior for JSON and XML-based tool syntaxes.

### Compatibility constraints

- Do not silently change the default public OpenAI-compatible stream payload shape.
- Non-streaming responses should exclude reasoning by default.
- Default public clients should continue receiving valid completion streams even before app-specific reasoning support is exposed.

### Performance constraints

- The parser must be incremental.
- No whole-stream rescans on every token.
- No model-specific regex trees evaluated repeatedly in the hot path.

---

## Current Baseline

Current local runtime events:

```swift
public enum ModelRuntimeEvent: Sendable, Equatable {
    case tokens(String)
    case toolInvocation(name: String, argsJSON: String)
}
```

Current relevant files:

- `Sources/Inference/GenerationTypes.swift`
- `Sources/Inference/StreamAccumulator.swift`
- `Sources/Inference/ToolDetection.swift`
- `Sources/Inference/ModelRuntime.swift`
- `Sources/Inference/MLXService.swift`
- `Sources/LLMServerModels/OpenAIModels.swift`
- `Sources/Providers/OpenAIProvider.swift`
- `Sources/Providers/AnthropicProvider.swift`
- `Sources/Providers/GeminiProvider.swift`

Current limitations:

- reasoning tags are treated as ordinary text
- reasoning markers can be split across token boundaries
- local runtime has no first-class reasoning event
- provider adapters flatten content to text without a shared reasoning normalization path

---

## Recommended End-State Architecture

Implement in this shape, but land it incrementally:

### Internal semantic event model

Additive first step:

```swift
public enum ModelRuntimeEvent: Sendable, Equatable {
    case tokens(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
}
```

### Shared reasoning segmenter

Add a focused incremental parser that emits:

```swift
enum ReasoningSegment: Equatable {
    case content(String)
    case reasoning(String)
}
```

### Shared normalized stream model

After the local path is stable, introduce:

```swift
public enum NormalizedStreamEvent: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case toolInvocation(name: String, argsJSON: String)
    case finish(reason: String?)
}
```

Why this structure:

- `ModelRuntimeEvent` solves local inference first
- `ReasoningSegment` keeps parsing isolated and testable
- `NormalizedStreamEvent` gives local and remote providers a shared semantic target later

---

## Default Decisions

These are the default decisions for implementation unless explicitly overridden.

1. Supported inline reasoning tags are allowlisted, not arbitrary.
2. Initial allowlist is: `think`, `thinking`.
3. Unknown tags remain ordinary answer content.
4. Normalized reasoning events strip the raw tags.
5. Non-streaming responses exclude reasoning from final assistant text.
6. Tool-call detection wins over reasoning segmentation for valid tool blocks.
7. Provider-native structured reasoning is preferred over reparsing flattened text.
8. Default public OpenAI-compatible streaming does not expose reasoning separately.

---

## TDD Rules

Every implementation phase must follow this exact sequence:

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

## Phase 0 - Baseline Lock-In

Purpose:

- lock down current streaming behavior before introducing reasoning support

### Red

Expand existing coverage in `Tests/InferenceTests/StreamAccumulatorTests.swift` to explicitly protect:

- plain token text emission
- stop-sequence truncation
- incomplete UTF-8 handling
- JSON tool-call detection
- `<tool_call>...</tool_call>` detection
- GLM-style XML tool-call detection
- `<function=...>` / `<parameter=...>` detection
- no token leakage from masked tool-call blocks

### Green

- Only fix tests if they reveal existing breakage unrelated to the new feature.
- Do not add reasoning support yet.

### Refactor

- Consolidate test helpers if needed.
- Keep all behavior unchanged.

### Exit criteria

- Current stream behavior is explicitly documented by tests.
- No production behavior changes beyond bug-for-bug stabilization.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 1 - Define reasoning behavior at the parser boundary

Purpose:

- specify the target reasoning behavior before touching runtime code

### Red

Create `Tests/InferenceTests/ReasoningDetectionTests.swift` with failing tests for:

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

Recommended first-version fallback behavior:

- malformed/incomplete reasoning markup is flushed as ordinary content, not dropped

### Green

Implement `Sources/Inference/ReasoningDetection.swift` with the smallest incremental parser that passes the above tests.

Implementation constraints:

- allowlisted tag names only
- incremental state machine
- small rolling buffer
- no full XML parser
- no full-buffer regex rescans

### Refactor

- tighten buffer logic
- remove duplicated parser branches
- keep all tests green

### Exit criteria

- `ReasoningDetection` exists and is independently tested.
- It handles split opening and closing tags correctly.
- It strips reasoning tags from emitted segments.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 2 - Integrate reasoning detection into `StreamAccumulator`

Purpose:

- make local streamed token output reasoning-aware without changing higher layers yet

### Red

Add failing tests to `StreamAccumulatorTests.swift` for:

- `<think>reasoning</think>` emits reasoning events, not raw tagged text
- `<thinking>reasoning</thinking>` emits reasoning events
- normal content before and after a reasoning block remains `.tokens(...)`
- multiple reasoning blocks preserve order
- malformed/incomplete reasoning blocks do not lose surrounding answer text
- reasoning tags inside valid tool-call blocks do not escape separately
- reasoning text elsewhere does not break tool-call detection

### Green

Integrate `ReasoningDetection` into `StreamAccumulator`.

Required behavior:

- decoded text that is not part of a tool block flows through `ReasoningDetection`
- resulting segments emit as:
  - `.tokens(String)` for answer content
  - `.reasoning(String)` for reasoning content
- tool invocation detection keeps current precedence

Ordering rule:

- valid tool-call parsing remains authoritative over reasoning parsing for the same block

### Refactor

- extract private helpers if necessary
- keep the incremental hot path tight
- avoid broad rewrites of unrelated stop/tool logic

### Exit criteria

- `StreamAccumulator` emits reasoning events for allowlisted inline tags.
- Existing tool-call tests still pass.
- No raw reasoning tags leak into answer token events.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 3 - Extend the runtime event contract

Purpose:

- make reasoning a first-class local runtime concept

### Red

Add failing tests for any code paths switching over `ModelRuntimeEvent`, including:

- equality/round-trip expectations in tests that use event matching
- stream consumers that currently assume only `.tokens` or `.toolInvocation`

### Green

Update `Sources/Inference/GenerationTypes.swift`:

- add `case reasoning(String)` to `ModelRuntimeEvent`

Update affected call sites and tests with the smallest necessary changes.

### Refactor

- consolidate switch statements where helpful
- do not rename `.tokens` to `.content` in this phase

### Exit criteria

- The event model supports reasoning explicitly.
- All local stream consumers compile and tests pass.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 4 - Add a richer local streaming API

Purpose:

- stop flattening local event semantics too early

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

- keep `streamWithTools(...) -> AsyncThrowingStream<String, Error>` as a compatibility adapter for callers that still need flattened output
- adapt it from the richer event stream rather than rebuilding semantics separately

### Refactor

- minimize duplication between `streamEventsWithTools` and `streamWithTools`
- keep compatibility wrappers thin

### Exit criteria

- There is a local internal stream path that preserves reasoning vs answer semantics.
- Legacy flat-string streaming still works.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 5 - Update non-streaming local completion behavior

Purpose:

- prevent reasoning from leaking into final default assistant text

### Red

Add failing tests for `ModelRuntime.respondWithTools` and `MLXService.completeChat` covering:

- reasoning + answer yields only answer in non-streaming final content
- reasoning-only output yields empty final text or the documented fallback
- tool invocation behavior remains unchanged

### Green

Update `ModelRuntime.respondWithTools` to:

- accumulate `.tokens(...)`
- ignore `.reasoning(...)`
- still throw on `.toolInvocation(...)`

Review `MLXService.completeChat` to ensure reasoning is not reintroduced into final assistant content.

### Refactor

- keep reasoning filtering in one clear place where possible

### Exit criteria

- Non-streaming completions exclude reasoning by default.
- Existing tool invocation semantics remain intact.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 6 - Introduce a shared semantic stream model

Purpose:

- create one semantic representation that both local and remote streaming can target

### Red

Add failing unit tests for a new normalized stream model and its mappers:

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

- keep mapping logic out of handler files
- prefer dedicated mapper helpers

### Exit criteria

- The codebase has a shared semantic stream representation.
- The local inference path can project into it.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 7 - Provider investigation and test harness first

Purpose:

- learn actual provider-native reasoning shapes before shipping provider normalization

### Red

Add or extend provider tests for:

- OpenAI-compatible streaming
- Anthropic streaming
- Gemini streaming

Tests should initially document current behavior and add placeholders/failing cases for structured reasoning when sample payloads are available.

At minimum, add fixtures or test notes for:

- plain content delta
- finish delta
- potential provider-native reasoning field or block
- fallback tagged reasoning text in provider content

### Green

Do the investigation and encode the observed shapes into tests before broad provider refactors.

Expected outputs of this phase:

- provider fixtures showing real or representative reasoning-bearing payloads
- clear documentation in tests of what each provider exposes or does not expose

### Refactor

- consolidate shared provider stream-fixture helpers if useful

### Exit criteria

- The provider layer has test fixtures that describe real reasoning-bearing stream shapes.
- Implementation does not have to guess provider semantics later.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 8 - Normalize provider-native reasoning

Purpose:

- extend reasoning-aware semantics beyond local inference

### Red

Enable failing provider tests for:

- structured provider-native reasoning mapped to `.reasoning(...)`
- tagged reasoning text handled through shared segmentation where appropriate
- plain content still mapped to `.content(...)`
- finish reasons still preserved
- tool-call-related behavior not regressed

### Green

Implement provider normalization with these rules:

- if the provider exposes structured reasoning separately, map it directly to semantic reasoning events
- if the provider only emits text, preserve it and optionally run it through shared reasoning segmentation at the correct layer
- do not duplicate balanced-tag parsing inside every provider

Recommended shape:

- provider-specific adapters map into `NormalizedStreamEvent`

### Refactor

- centralize shared provider-normalization utilities where justified
- keep provider files focused on protocol translation, not generic parsing logic

### Exit criteria

- At least the supported providers with real reasoning payloads can normalize reasoning semantically.
- Providers without structured reasoning remain correct and backward compatible.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 9 - Expose an app-facing reasoning-aware path

Purpose:

- let the app consume reasoning semantics directly without breaking public clients

### Red

Add failing integration tests for the chosen app-facing path.

Recommended default path:

- internal app-facing endpoint or internal stream mode

Tests must cover:

- local reasoning split across fragments is reconstructed correctly
- answer text remains separate from reasoning text
- tool invocation still works
- provider-native reasoning arrives as reasoning when supported
- default public OpenAI-compatible path remains unchanged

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
- do not let UI concerns leak deep into inference code

### Exit criteria

- The app has a backend-supported reasoning-aware stream path.
- Legacy public clients remain backward compatible.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 10 - Public compatibility and documentation pass

Purpose:

- make the final behavior explicit and documented

### Red

Add failing integration/API tests if a new internal or opt-in reasoning mode affects routing or payloads.

### Green

Update compatibility surfaces as needed:

- OpenAI-compatible streaming adapters
- Anthropic/Gemini compatibility adapters if applicable
- `API.md` for any new opt-in or internal reasoning-aware path that should be documented

Do not document behavior that has not shipped.

### Refactor

- simplify adapter code after behavior is fixed and tested

### Exit criteria

- Final reasoning behavior is documented where appropriate.
- Default public protocol behavior remains explicit and stable.

### Regression gate

- [ ] `swift build`
- [ ] `swift test`

---

## Phase 11 - Performance and resilience hardening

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

## Implementation Checklist

This is the condensed execution sequence.

1. Lock current streaming behavior with tests.
2. Build and test `ReasoningDetection` in isolation.
3. Integrate reasoning segmentation into `StreamAccumulator`.
4. Extend `ModelRuntimeEvent` with `.reasoning(String)`.
5. Add a richer internal streaming API preserving event semantics.
6. Exclude reasoning from default non-streaming final completions.
7. Introduce `NormalizedStreamEvent` and local mappers.
8. Add provider fixtures/tests describing real reasoning-bearing payloads.
9. Normalize provider-native reasoning into semantic stream events.
10. Expose an app-facing reasoning-aware stream path.
11. Update compatibility adapters and docs.
12. Add resilience and performance guardrails.

---

## Definition Of Done

This work is done when all of the following are true:

- local streamed reasoning is segmented correctly even when tags split across chunk boundaries
- supported inline reasoning tags work without model-specific logic
- malformed reasoning tags do not silently drop content or corrupt the stream
- tool-call detection still passes all existing JSON/XML tool-call cases
- non-streaming default completions exclude reasoning text
- there is a richer internal/app-facing reasoning-aware stream contract
- provider-native reasoning is normalized where supported and covered by tests
- default public OpenAI-compatible behavior remains backward compatible
- `swift build` succeeds
- `swift test` passes
