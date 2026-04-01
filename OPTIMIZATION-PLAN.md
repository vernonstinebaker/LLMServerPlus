# LLMServerPlus Optimization Plan

## Overview
While the current architecture of LLMServerPlus effectively leverages caching, memory bound checking, and asynchronous streaming, it is not purely optimal. Several underlying systems currently trade peak hardware utilization for implementation simplicity.

This document outlines a step-by-step plan for an Agent to safely implement further optimizations across both the **Local MLX Inference Engine** and the **Cloud Provider Proxy**.

---

## Opportunity 1: Non-Blocking MLX Graph Evaluation ✅ COMPLETED
### Context
In `MLXGenerationEngine.swift`, after the initial cache graph additions or prefill steps, the engine invokes `eval(arraysToEval)` directly on the actor/task thread. `eval` compiles and executes the computational graph synchronously on the host MLX/GPU sync point. In a highly concurrent proxy layer, blocking a Swift concurrency pool thread impacts the throughput of other async web request handlers.
### Implementation Plan
1. **Audit Blocking Sites**: Identify all raw `eval()` sync points inside `MLXGenerationEngine.swift` and `ModelRuntime.swift` (e.g., `buildPrefixCache`).
2. **Isolate MLX Threading**: 
   - Wrap heavy `eval()` and model generation operations inside a dedicated `Task.detached` or map them onto a dedicated `@MLXExecutor` custom global actor.
   - Alternatively, use `await Task.yield()` intelligently around generation boundaries to ensure the NIO HTTP threads are never starved by the GPU synchronization calls.
3. **Verification**: 
   - Run `swift test` and use Instruments to trace `swift_task_switch`. Validate that MLX inference tasks do not stall the `RequestHandler` NIO threads taking incoming API health/status checks during active generation.

---

## Opportunity 2: Serialized SSD Disk IO Pipelining ✅ COMPLETED
### Context
When the KV Cache (`KVCacheStore.swift`) exceeds its active RAM limit, it offloads memory instances to the SSD. Currently, it spawns an unbounded `Task.detached(priority: .background)` for every eviction. If a user swaps context rapidly, or if max RAM is very low, this can spawn numerous concurrent heavy SSD writes (tens of gigabytes), thrashing the disk controller and bottlenecking the system.
### Implementation Plan
1. **Establish an IO Coordinator**: 
   - Abstract the `savePromptCache` / `FileManager` operations inside a new global actor or an isolated queued struct: `actor CacheIODispatcher`.
2. **Queueing writes**:
   - Instead of detached unstructured tasks, route disk eviction payloads to this dispatcher.
   - The dispatcher processes eviction requests synchronously in a FIFO manner to guarantee maximum sequential write speeds across the SSD without controller thrashing.
3. **Cancellation & Throttling**: 
   - If a session is recalled *before* its eviction finishes, the IO queue must drop the pending write request (rather than double-loading).
4. **Verification**: 
   - Add unit tests inside `KVCacheStoreTests` that trigger 10 rapid parallel evictions, guaranteeing no more than 1 overlapping `safetensors` write is actively bridging to disk.

---

## Opportunity 3: Zero-Allocation Byte Streams for Proxying ✅ COMPLETED
### Context
In `AnthropicProvider.swift` and `OpenAIProvider.swift`, Server-Sent Events (SSE) stream processing converts underlying network bytes into `String` (`bytes.lines`), drops the `"data: "` prefix using `String` slicing, converts back to `Data` (`payload.data(using: .utf8)`), and then decodes via `JSONCoding`. High token-per-second streams suffer from extreme memory allocation and garbage collection overheads per character payload.
### Implementation Plan
1. **Refactor HTTPTransport SSE Yields**:
   - Change `HTTPTransport` to natively yield raw chunked `Data` streams (or `[UInt8]`) rather than decoding to UTF-8 `String.lines` universally.
2. **Direct Data Parsing**:
   - Read the incoming bytes. Scan specifically for the ASCII markers of `\n\ndata: ` using optimized byte pointers.
   - Pass the raw slice of `Data` directly into `JSONCoding.decode(AnthropicStreamEvent.self, from: rawDataSequence)`.
3. **Bypass Conversions**:
   - Completely eliminate the `String` memory bridge for parsing. Avoid mutating and allocating new strings constantly just to extract the `.text` delta index.
4. **Verification**: 
   - Target the proxy inference benchmark scripts (or `ProviderService` tests). Prove that memory allocations (via Allocation Instruments) are reduced significantly during dense streaming responses.

---

## Opportunity 4: Decoder & Encoder Pooling ✅ COMPLETED
### Context
Throughput on the `/v1/chat/completions` NIO HTTP handler involves immense JSON encoding and decoding (`JSONCoding.swift`). The application implicitly allocates new Foundation `JSONDecoder` and `JSONEncoder` instances for every HTTP transmission and every proxy provider hop.
### Implementation Plan
1. **Implement Thread-Local Pooling**:
   - Since Foundation JSON coders are thread-safe or can be localized, configure a shared pool or `ThreadLocal` structure that reuses the allocated `JSONDecoder` and `JSONEncoder` components instead of rebuilding them (and reconfiguring `.withoutEscapingSlashes`) per cycle.
2. **Apply Globally**:
   - Update `LLMServerModels/JSONCoding.swift` to serve proxy routines from this persistent memory pool.
3. **Verification**: 
   - Ensure pure functional conversion tests around API DTOs seamlessly pass, proving that the pooled decoders aren't caching dirty buffer state across requests.
