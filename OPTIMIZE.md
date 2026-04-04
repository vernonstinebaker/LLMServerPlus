# LLMServerPlus Optimization Plan

> Comparative analysis against Ollama (github.com/ollama/ollama). Each section is self-contained and can be implemented independently by an agent.

---

## Priority 1: Prompt Caching (Longest Prefix Matching)

**Impact:** HIGH | **Effort:** MEDIUM

### Problem
Every request processes the full prompt from scratch, including system prompts and conversation history that rarely change between turns. Ollama finds the slot with the longest common prefix with the new prompt, removes only the non-matching suffix from the KV cache, and reuses the prefix.

### Our Current State
`KVCacheStore.swift` stores KV data per model but does **no prompt caching across requests**. `MLXGenerationEngine.swift` has KV cache reuse logic (lines 166-216) that checks if the current prompt shares a prefix with the *previous* request, but this is single-request-only and doesn't persist across concurrent slots.

### Ollama's Approach
- `runner/llamarunner/cache.go` — `findLongestCacheSlot()` scans all idle slots, finds the one with the longest common prefix with the new prompt
- `findBestCacheSlot()` for multi-user: forks cache by copying prefix from best-match slot using `KvCacheSeqCp()`
- Removes only the non-matching suffix, reusing the prefix computation
- Hash-based multimodal caching for images (`maphash.Hash`)

### Implementation Plan

#### 1.1 Add Prompt Hash Indexing
**File to modify:** `Sources/Inference/KVCacheStore.swift`

Add a new struct that maps prompt prefixes to cached KV states:

```swift
struct PromptCacheEntry {
    let promptHash: UInt64          // Rolling hash of token IDs
    let tokenIds: [Int]             // Full token sequence for verification
    let kvState: KVCacheState       // Deep-copyable KV cache snapshot
    let modelId: String
    let lastAccessed: Date
    let tokenCount: Int
}
```

Implement a rolling hash function for token sequences (Rabin-Karp style):
- Hash the first N tokens of a prompt
- Store the full token sequence for collision verification
- Use `UInt64` with a large prime modulus

#### 1.2 Longest Prefix Matching Algorithm
**File to modify:** `Sources/Inference/MLXGenerationEngine.swift`

Before running prefill, check the prompt cache:

```swift
func findPromptCacheMatch(tokens: [Int], modelId: String) -> (matchedPrefix: [Int], cacheState: KVCacheState?)? {
    // Iterate cached entries for this model
    // For each entry, find longest common prefix length
    // Return the entry with the longest match (must be > threshold, e.g., 16 tokens)
}
```

Algorithm:
1. Compute rolling hash of input tokens
2. Look up matching hash entries in prompt cache
3. For hash collisions, verify by comparing actual token IDs
4. Return the entry with the longest matching prefix
5. If match found, restore KV state and only prefill the suffix

#### 1.3 KV State Restoration
**File to modify:** `Sources/Inference/MLXGenerationEngine.swift`

When a prefix match is found:
1. Deep-copy the cached KV state into the current generation context
2. Set the generation position to the end of the matched prefix
3. Run prefill only on the remaining tokens (suffix)
4. Update the cache entry's `lastAccessed` timestamp

#### 1.4 Cache Eviction Policy
**File to modify:** `Sources/Inference/KVCacheStore.swift`

- LRU eviction when cache exceeds memory budget
- Budget = 25% of available RAM after model weights
- Maximum 32 prompt cache entries per model
- Evict entries older than 30 minutes
- Entries with < 16 token matches are not cached (not worth the overhead)

#### 1.5 System Prompt Prefix Optimization
**File to modify:** `Sources/Inference/MLXGenerationBackend.swift`

For the common case of repeated system prompts:
1. Hash the system prompt tokens separately
2. Pre-compute and cache the KV state for the system prompt alone
3. On each request, restore system prompt KV state, then prefill the user message
4. This is the highest-ROI variant since system prompts are identical across many requests

### Files to Create
- `Sources/Inference/PromptCache.swift` — Prompt hash indexing and LRU management

### Files to Modify
- `Sources/Inference/KVCacheStore.swift` — Add prompt cache storage and eviction
- `Sources/Inference/MLXGenerationEngine.swift` — Add prefix matching before prefill
- `Sources/Inference/MLXGenerationBackend.swift` — System prompt pre-caching

### Tests Required
- Unit: Rolling hash correctness, collision handling
- Unit: Longest prefix matching with various overlap scenarios
- Integration: Request with cached system prompt skips full prefill
- Integration: Cache eviction under memory pressure

---

## Priority 2: Continuous Batching

**Impact:** HIGH | **Effort:** HIGH

### Problem
Our current model processes requests **independently** — one request at a time per slot. Each `generate()` call runs its own forward loop. With continuous batching, multiple sequences share a single forward pass, dramatically increasing throughput.

### Our Current State
`ModelRuntime.swift` (lines 282-430) manages concurrent slots, but each slot runs its own `MLXGenerationEngine.generate()` independently. There is **no batching** across requests.

### Ollama's Approach
- `runner/llamarunner/runner.go` — `processBatch()` iterates all active slots, filling a single batch with tokens from different sequences
- `runner/ollamarunner/runner.go` — New engine with `forwardBatch()` / `computeBatch()` pipeline that overlaps batch preparation with GPU computation
- Single `Decode(batch)` call processes all active sequences simultaneously
- Each sequence is sampled independently from the batched logits

### Implementation Plan

#### 2.1 Slot-Based Generation Engine
**File to create:** `Sources/Inference/BatchedGenerationEngine.swift`

Create a new engine that manages multiple concurrent sequences:

```swift
actor BatchedGenerationEngine {
    private var slots: [GenerationSlot]
    private let model: LanguageModel
    private let maxBatchSize: Int
    
    struct GenerationSlot {
        let id: String
        var tokenIds: [Int]
        var kvCache: KVCache
        var isComplete: Bool
        var stopSequences: [String]
        var maxTokens: Int
        var stream: AsyncThrowingStream<TokenGeneration, Error>.Continuation?
    }
}
```

#### 2.2 Batch Construction
Each generation step:
1. Collect all tokens that need processing from each active slot
2. Build a single batched input tensor with position IDs
3. Run one `model(batch)` forward pass
4. Extract per-slot logits using gather/scatter
5. Sample each slot independently
6. Append sampled tokens to respective slots
7. Check stop conditions per slot
8. Remove completed slots, accept new ones

#### 2.3 Position ID Management
Critical for correctness:
- Each slot tracks its own position counter
- Position IDs in the batch are `[slot0_pos0, slot0_pos1, ..., slot1_pos0, ...]`
- KV cache indices are per-slot, not global
- Use MLX's `arange` and concatenation to build position tensors

#### 2.4 Batched Sampling
```swift
func sampleBatched(logits: MLXArray, temperatures: [Float], topPs: [Float]) -> [Int] {
    // Apply temperature scaling per-slot
    // Apply top-p filtering per-slot
    // Sample from categorical distribution
    // Return array of token IDs, one per slot
}
```

#### 2.5 Integration with Existing Scheduler
**File to modify:** `Sources/Inference/ModelRuntime.swift`

Replace the current `dispatchSlot()` that creates independent `Task`s:
1. Requests still enter the priority queue as before
2. Instead of launching individual tasks, add them to the batched engine's slot pool
3. The batched engine runs a single loop that processes all active slots
4. Each slot's output stream yields tokens independently to its caller
5. When a slot completes, it's removed and the next queued request takes its place

#### 2.6 Backward Compatibility
- Keep `MLXGenerationEngine` as a fallback for single-request mode
- Use batched engine when `maxConcurrentSlots > 1`
- Single slot (`maxConcurrentSlots == 1`) uses the existing engine (no overhead)

### Files to Create
- `Sources/Inference/BatchedGenerationEngine.swift` — Core batching logic
- `Sources/Inference/BatchedSampler.swift` — Per-slot sampling from batched logits

### Files to Modify
- `Sources/Inference/ModelRuntime.swift` — Integrate batched engine into slot dispatch
- `Sources/Inference/MLXGenerationBackend.swift` — Route to batched vs single engine

### Tests Required
- Unit: Batch construction with varying slot sizes
- Unit: Position ID correctness across slots
- Unit: Per-slot sampling produces independent results
- Integration: Two concurrent requests complete with correct outputs
- Integration: Slot completion and replacement works correctly
- Performance: Throughput comparison (batched vs independent)

---

## Priority 3: KV Cache Quantization

**Impact:** HIGH | **Effort:** MEDIUM

### Problem
KV cache is stored in full precision (float32/float16), consuming significant memory. Ollama supports `q8_0` and `q4_0` KV cache formats, reducing VRAM usage by 2-4x.

### Our Current State
`RuntimeConfig.swift` (lines 23-46) enables 8-bit KV quantization when headroom < 16GB, but this is a simple on/off toggle. `KVCacheStore.swift` has no actual quantization implementation — it stores raw MLX arrays.

### Ollama's Approach
- `OLLAMA_KV_CACHE_TYPE` env var: `q8_0`, `q4_0`, `f16` (default)
- Requires Flash Attention to be enabled for quantized KV cache
- Quantization is applied per-layer during cache storage
- Dequantization happens during attention computation

### Implementation Plan

#### 3.1 Quantized KV Cache Storage
**File to modify:** `Sources/Inference/KVCacheStore.swift`

Add quantized storage variants:

```swift
enum KVCacheFormat {
    case float16       // Default, highest quality
    case int8          // 2x memory reduction, ~0.1% quality loss
    case int4          // 4x memory reduction, ~0.5% quality loss
}

struct QuantizedKVCache {
    let keys: MLXArray        // Quantized key tensors
    let values: MLXArray      // Quantized value tensors
    let keyScales: MLXArray   // Per-block scales for dequantization
    let valueScales: MLXArray
    let format: KVCacheFormat
}
```

#### 3.2 Per-Layer Quantization
For INT8 quantization (block size 64):
1. Split each KV tensor into blocks of 64 elements
2. For each block: compute `scale = max(abs(block)) / 127.0`
3. Quantize: `quantized = round(block / scale).clip(-128, 127).astype(int8)`
4. Store quantized values + scales

For INT4 quantization (block size 32):
- Same approach with `scale = max(abs(block)) / 7.0`
- Pack two int4 values per byte

#### 3.3 Dequantization During Attention
**File to modify:** `Sources/Inference/MLXGenerationEngine.swift`

Before computing attention:
1. Load quantized KV cache
2. Dequantize: `dequantized = quantized.astype(float16) * scale`
3. Run attention computation with dequantized tensors
4. MLX's lazy evaluation should fuse dequantize + attention into a single kernel

#### 3.4 Adaptive Quantization Policy
**File to modify:** `Sources/Inference/RuntimeConfig.swift`

```swift
func kvCacheFormat(headroomBytes: Int, modelSizeBytes: Int) -> KVCacheFormat {
    let totalBudget = headroomBytes
    let estimatedKVSize = estimateKVCacheSize(modelSizeBytes, maxContextLength)
    
    if estimatedKVSize <= totalBudget {
        return .float16
    } else if estimatedKVSize / 2 <= totalBudget {
        return .int8
    } else {
        return .int4
    }
}
```

#### 3.5 Configuration
**File to modify:** `Sources/LLMServerModels/ServerConfig.swift`

Add `kvCacheFormat: String` configuration option with values `"auto"`, `"fp16"`, `"int8"`, `"int4"`.

### Files to Modify
- `Sources/Inference/KVCacheStore.swift` — Add quantized storage
- `Sources/Inference/MLXGenerationEngine.swift` — Dequantize before attention
- `Sources/Inference/RuntimeConfig.swift` — Adaptive quantization policy
- `Sources/LLMServerModels/ServerConfig.swift` — Configuration option

### Tests Required
- Unit: Quantize/dequantize round-trip accuracy
- Unit: Memory usage comparison (fp16 vs int8 vs int4)
- Integration: Generation quality comparison (perplexity) across formats
- Integration: Memory budget correctly selects format

---

## Priority 4: Async Generation Pipeline (CPU/GPU Overlap)

**Impact:** HIGH | **Effort:** HIGH

### Problem
Our generation loop is synchronous: tokenize → prefill → decode → yield → repeat. CPU waits for GPU to finish each step before preparing the next.

### Our Current State
`MLXGenerationEngine.swift` runs a simple loop: `model.forward()` → sample → yield. Each iteration blocks on GPU completion.

### Ollama's Approach
`runner/ollamarunner/runner.go` uses a three-channel pipeline:
```
forwardBatch()    → prepare next batch (CPU)
    ↓ (parallel)
computeBatch()    → GPU compute on current batch
    ↓
predictForwardBatch() → sample tokens, prepare next batch inputs
```
Channels (`inputsReadyCh`, `computeStartedCh`, `outputsReadyCh`) synchronize stages.

### Implementation Plan

#### 4.1 Pipeline Architecture
**File to create:** `Sources/Inference/PipelineGenerationEngine.swift`

Use Swift's `AsyncStream` and `Task` to create a pipelined generation loop:

```swift
actor PipelineGenerationEngine {
    private var currentStep: Task<MLXArray, Error>?    // GPU compute
    private var nextBatch: BatchInput?                  // CPU-prepared
    
    func step(tokens: [Int]) async throws -> MLXArray {
        // If there's a pending GPU computation, await it
        // While GPU runs, prepare the next batch on CPU
        // Return current step's result
    }
}
```

#### 4.2 Two-Stage Pipeline
Stage 1 (CPU): Prepare next batch
- Build token tensor, position IDs, attention mask
- This is pure CPU work, no GPU dependency

Stage 2 (GPU): Run forward pass
- Execute `model(batch)` on GPU
- Return logits

Stage 3 (CPU): Sample and prepare next
- Sample from logits
- Build next batch input
- Kick off Stage 2 for next iteration

#### 4.3 Implementation with Swift Concurrency
```swift
func generatePipeline(prompt: [Int]) -> AsyncThrowingStream<TokenGeneration, Error> {
    AsyncThrowingStream { continuation in
        Task {
            var nextBatch = buildBatch(tokens: prompt, positions: 0..<prompt.count)
            
            while !isComplete {
                // Start GPU computation for current batch
                let logitsTask = Task { try model.forward(nextBatch) }
                
                // Prepare NEXT batch on CPU while GPU runs
                // (speculative — we don't know the sampled token yet)
                // Instead: prepare the batch structure, fill in token after sampling
                
                let logits = try await logitsTask.value
                let token = sample(logits)
                
                // Build next batch with sampled token
                nextBatch = buildBatch(tokens: [token], positions: [position])
                
                continuation.yield(TokenGeneration(token: token, ...))
            }
        }
    }
}
```

#### 4.4 Realistic Overlap Strategy
True overlap is limited because each step depends on the previous step's sampled token. However, we can overlap:
1. **Token-to-text decoding** (CPU) with **next forward pass** (GPU)
2. **SSE chunk writing** (I/O) with **next forward pass** (GPU)
3. **Stop sequence checking** (CPU) with **next forward pass** (GPU)

This is more achievable than full pipeline parallelism:

```swift
func generateWithOverlap() -> AsyncThrowingStream<TokenGeneration, Error> {
    AsyncThrowingStream { continuation in
        Task {
            var pendingWork: Task<Void, Error>?
            
            while !isComplete {
                let token = try await generateToken()
                
                // Start CPU work (decoding, stop check) in parallel with next GPU step
                let cpuWork = Task {
                    let text = try decode(token)
                    checkStopSequences(text)
                }
                
                let gpuWork = Task {
                    try await generateToken()  // Next iteration
                }
                
                // Wait for both, yield result
                let (text, nextToken) = try await (cpuWork.value, gpuWork.value)
                continuation.yield(TokenGeneration(text: text, ...))
            }
        }
    }
}
```

### Files to Create
- `Sources/Inference/PipelineGenerationEngine.swift` — Pipelined generation

### Files to Modify
- `Sources/Inference/MLXGenerationBackend.swift` — Route to pipeline engine when beneficial

### Tests Required
- Unit: Pipeline produces identical output to sequential generation
- Integration: Latency comparison (pipeline vs sequential)
- Integration: Correctness under concurrent requests

---

## Priority 5: Token Repeat Detection (Loop Prevention)

**Impact:** MEDIUM | **Effort:** LOW

### Problem
Models can get stuck in repetition loops, generating the same phrase indefinitely. This wastes compute and produces poor output.

### Our Current State
No loop detection. `StreamAccumulator.swift` handles stop sequences but not repetition.

### Ollama's Approach
Tracks repeated tokens and aborts if the same token repeats N times (default 30+). Simple sliding window check.

### Implementation Plan

#### 5.1 Add Repeat Detection to StreamAccumulator
**File to modify:** `Sources/Inference/StreamAccumulator.swift`

Add to the `StreamAccumulator` struct:

```swift
private var recentTokens: [Int] = []
private let maxRepeatCount: Int = 32  // Configurable

private func checkForLoop(newToken: Int) -> Bool {
    recentTokens.append(newToken)
    if recentTokens.count > maxRepeatCount {
        recentTokens.removeFirst()
    }
    
    guard recentTokens.count >= maxRepeatCount else { return false }
    
    // Check if last N tokens are all the same
    let lastToken = recentTokens.last!
    let allSame = recentTokens.suffix(maxRepeatCount).allSatisfy { $0 == lastToken }
    if allSame { return true }
    
    // Check for repeating n-grams (e.g., "the cat sat on the cat sat on")
    if recentTokens.count >= 8 {
        let half = recentTokens.count / 2
        let firstHalf = recentTokens[..<half]
        let secondHalf = recentTokens[half...]
        if firstHalf.elementsEqual(secondHalf) { return true }
    }
    
    return false
}
```

#### 5.2 Integration
In `next()` method, after receiving a new token:
```swift
if checkForLoop(newToken: token.id) {
    generationTask.cancel()
    yield .finish(reason: .loopDetected)
    return nil
}
```

#### 5.3 Add Finish Reason
**File to modify:** `Sources/LLMServerModels/OpenAIModels.swift`

Add `.loopDetected` to the `FinishReason` enum. Include in response:
```json
"finish_reason": "loop_detected"
```

Also add to usage stats:
```json
"usage": {
    "loop_detected": true
}
```

#### 5.4 Configuration
**File to modify:** `Sources/LLMServerModels/ServerConfig.swift`

Add `maxRepeatTokens: Int?` (default 32, `nil` to disable).

### Files to Modify
- `Sources/Inference/StreamAccumulator.swift` — Add loop detection
- `Sources/LLMServerModels/OpenAIModels.swift` — Add finish reason
- `Sources/LLMServerModels/ServerConfig.swift` — Configuration

### Tests Required
- Unit: Detects single-token repetition
- Unit: Detects n-gram repetition
- Unit: Does not false-positive on normal text
- Integration: Generation stops cleanly on loop detection

---

## Priority 6: Model Warm Pool

**Impact:** MEDIUM | **Effort:** MEDIUM

### Problem
Our current model loading is on-demand: first request triggers load, subsequent requests benefit. But if a model is evicted (idle timeout), the next request pays the full load cost again.

### Our Current State
`MLXGenerationBackend.swift` (lines 301-325) has idle eviction with configurable timeout (default 600s). `loadingTasks` dictionary prevents concurrent duplicate loads. But there's no proactive warming or pool management.

### Ollama's Approach
- `server/sched.go` — Model-level scheduler keeps models in memory with expiration timers
- `findRunnerToUnload()` — Sorts loaded runners by session duration (shortest first), prefers idle runners
- `OLLAMA_KEEP_ALIVE` — Configurable keep-alive duration (default 5m)
- Waits for in-flight requests before evicting

### Implementation Plan

#### 6.1 Model Pool Manager
**File to create:** `Sources/Inference/ModelPool.swift`

```swift
actor ModelPool {
    private var loadedModels: [String: ModelEntry]
    private var warmPool: [String: WarmModelEntry]  // Pre-warmed but not active
    
    struct WarmModelEntry {
        let modelId: String
        let loadTime: Date
        var lastAccessed: Date
        let weightsSize: Int
        let estimatedLoadTime: TimeInterval  // Historical average
        
        func shouldEvict(now: Date, keepAlive: TimeInterval) -> Bool {
            now.timeIntervalSince(lastAccessed) > keepAlive
        }
    }
}
```

#### 6.2 Proactive Warming
When a model is frequently requested:
1. Track request frequency per model
2. If a model is requested > N times per hour, keep it in warm pool after idle eviction
3. Warm pool stores the model path and metadata but releases GPU memory
4. On next request, reload from warm pool (faster than cold load because weights are mmap'd)

#### 6.3 Predictive Loading
When a model is evicted but has high request frequency:
1. Schedule a background reload after a delay (e.g., 30 seconds)
2. If no request comes within the delay, cancel the reload
3. If a request comes, the model is already loading or loaded

#### 6.4 Multi-Model Management
For systems with multiple models:
1. Track per-model access patterns
2. When memory is tight, evict least-frequently-used model first
3. Keep a "hot list" of top-N models that should always be warm
4. Configuration: `warmModelCount: Int` (default 2)

#### 6.5 Integration with Existing Eviction
**File to modify:** `Sources/Inference/MLXGenerationBackend.swift`

Modify `scheduleIdleEviction()` to:
1. Check if model is in the "frequently accessed" list
2. If yes, move to warm pool instead of full eviction
3. If no, proceed with full eviction as before

### Files to Create
- `Sources/Inference/ModelPool.swift` — Warm pool management

### Files to Modify
- `Sources/Inference/MLXGenerationBackend.swift` — Integrate with pool
- `Sources/LLMServerModels/ServerConfig.swift` — Add warm pool configuration

### Tests Required
- Unit: Warm pool eviction based on access patterns
- Unit: Predictive loading triggers correctly
- Integration: Frequently-used model stays warm, rarely-used model evicts

---

## Priority 7: Bounded Request Queue with Backpressure

**Impact:** MEDIUM | **Effort:** LOW

### Problem
Our current queue rejects requests when full but provides no feedback about queue depth or estimated wait time. Clients have no way to know if they should retry.

### Our Current State
`ModelRuntime.swift` (lines 282-336) has a priority queue with `maxQueueDepth` (default 10). When full, requests are rejected with an error. No backpressure headers or queue status API.

### Ollama's Approach
- `pendingReqCh` channel with configurable max queue size (`OLLAMA_MAX_QUEUE`, default 512)
- Returns `ErrMaxQueue` when queue is full
- Queue is managed by a dedicated scheduler goroutine

### Implementation Plan

#### 7.1 Queue Status Headers
**File to modify:** `Sources/ServerCore/RequestHandler.swift`

Add response headers to all inference requests:
```
X-Queue-Depth: 3
X-Queue-Max: 10
X-Estimated-Wait-Seconds: 12
X-Active-Slots: 1
X-Max-Slots: 4
```

#### 7.2 Queue Status Endpoint
**File to modify:** `Sources/ServerCore/Router.swift`

Add `GET /v1/queue/status` endpoint:
```json
{
    "queue_depth": 3,
    "queue_max": 10,
    "active_slots": 1,
    "max_slots": 4,
    "models_loaded": ["llama3.2:3b"],
    "estimated_wait_seconds": 12
}
```

#### 7.3 Retry-After Header
When queue is full, include `Retry-After: N` header with estimated wait time.

#### 7.4 Queue Depth Monitoring
**File to modify:** `Sources/Inference/ModelRuntime.swift`

Expose queue metrics:
```swift
var queueMetrics: QueueMetrics {
    QueueMetrics(
        depth: pendingRequests.count,
        maxDepth: maxQueueDepth,
        activeSlots: activeSlots.count,
        maxSlots: maxConcurrentSlots,
        avgGenerationTime: rollingAverageTime,
        estimatedWait: estimateWaitTime()
    )
}
```

### Files to Modify
- `Sources/ServerCore/RequestHandler.swift` — Add queue headers to responses
- `Sources/ServerCore/Router.swift` — Add queue status endpoint
- `Sources/Inference/ModelRuntime.swift` — Expose queue metrics
- `Sources/LLMServerModels/OpenAIModels.swift` — Add queue status response type

### Tests Required
- Unit: Queue metrics calculation
- Unit: Estimated wait time accuracy
- Integration: Headers present on inference responses
- Integration: Queue status endpoint returns correct data

---

## Priority 8: Skip Logits for Non-Final Tokens (Prefill Optimization)

**Impact:** MEDIUM | **Effort:** LOW

### Problem
During prefill, the model computes logits for every token in the prompt, but we only need the logits for the **last token** to continue generation. Computing logits for all tokens is wasted compute.

### Our Current State
`MLXGenerationEngine.swift` runs the full forward pass during prefill, computing logits for all prompt tokens.

### Ollama's Approach
Patch `0021-ggml-Decode-disable-output-all.patch` — Disables unnecessary output tensor computation during prompt processing. Only computes logits for the last token.

### Implementation Plan

#### 8.1 Selective Logit Computation
**File to modify:** `Sources/Inference/MLXGenerationEngine.swift`

During prefill:
1. Run the model forward pass normally (KV cache must be populated for all tokens)
2. Only extract/compute logits for the final position
3. MLX models typically return hidden states, not logits — the logits layer is a separate matrix multiplication
4. Skip the logits matrix multiplication for all but the last position

```swift
func prefill(tokens: [Int]) async throws -> MLXArray {
    // Run forward pass to populate KV cache
    // Only need hidden state at last position
    let hiddenStates = try model.forward(tokens, positions: 0..<tokens.count)
    
    // Only compute logits for last token
    let lastHidden = hiddenStates[0..., tokens.count - 1]
    let logits = lastHidden @ model.outputWeight.T
    
    return logits
}
```

#### 8.2 MLX-Specific Optimization
MLX's lazy evaluation may already optimize this if the graph only uses the last token's logits. Verify by:
1. Check if MLX prunes unused computations
2. If not, explicitly slice hidden states before the logits layer
3. Benchmark to confirm improvement

### Files to Modify
- `Sources/Inference/MLXGenerationEngine.swift` — Selective logit computation

### Tests Required
- Unit: Output matches full-logit prefill
- Performance: Prefill latency comparison

---

## Priority 9: Worst-Case Graph Reservation

**Impact:** MEDIUM | **Effort:** LOW

### Problem
MLX allocates GPU memory dynamically during computation. This can cause fragmentation and allocation failures mid-generation when memory is tight.

### Our Current State
`MLXGenerationBackend.swift` sets `Memory.cacheLimit` dynamically but doesn't pre-allocate the compute graph.

### Ollama's Approach
`runner/ollamarunner/runner.go` — `reserveWorstCaseGraph()` pre-allocates memory for the worst-case compute graph before loading weights. Tests both prompt batch size and decode batch size scenarios.

### Implementation Plan

#### 9.1 Pre-Allocation via Dummy Forward Pass
**File to modify:** `Sources/Inference/MLXGenerationBackend.swift`

After loading a model, run a dummy forward pass with maximum-size inputs:

```swift
func reserveMemory(model: LanguageModel, maxContextLength: Int, maxBatchSize: Int) {
    // Create dummy input with max context length
    let dummyTokens = MLXArray(repeating: 0, shape: [maxBatchSize, maxContextLength])
    let dummyPositions = MLXArray(repeating: 0, shape: [maxBatchSize, maxContextLength])
    
    // Run forward pass to allocate all compute graph memory
    let _ = try? model.forward(dummyTokens, positions: dummyPositions)
    
    // Clear the dummy output but keep the allocated memory
    Memory.clearCache()  // This clears the dummy output, not the graph
}
```

#### 9.2 Configuration
**File to modify:** `Sources/LLMServerModels/ServerConfig.swift`

Add `preallocateGraph: Bool` (default `true` when memory is constrained).

### Files to Modify
- `Sources/Inference/MLXGenerationBackend.swift` — Add pre-allocation
- `Sources/LLMServerModels/ServerConfig.swift` — Configuration

### Tests Required
- Integration: Model loads and generates correctly after pre-allocation
- Integration: No allocation failures during generation under memory pressure

---

## Priority 10: Sliding Window KV Cache

**Impact:** MEDIUM | **Effort:** MEDIUM

### Problem
For long conversations, the KV cache grows linearly with context length, eventually consuming all available memory. Sliding window attention keeps only the most recent N tokens in the cache.

### Our Current State
`RuntimeConfig.swift` sets `maxKV` based on system RAM but doesn't implement sliding window eviction. When context exceeds `maxKV`, behavior is undefined.

### Ollama's Approach
`kvcache/causal.go` — `NewSWACache()` and `NewSWAMemCache()` implement sliding window attention with configurable window size and memory size. Automatically evicts old tokens beyond the window.

### Implementation Plan

#### 10.1 Sliding Window KV Cache
**File to modify:** `Sources/Inference/KVCacheStore.swift`

Add sliding window support:

```swift
struct SlidingWindowKVCache {
    let windowSize: Int       // Number of tokens to keep
    let memorySize: Int       // Additional tokens kept in memory (for recall)
    private var keys: [MLXArray]
    private var values: [MLXArray]
    private var totalTokens: Int  // Total tokens seen (for position IDs)
    
    mutating func append(keys: MLXArray, values: MLXArray) {
        // Append new KV pairs
        // If total exceeds windowSize + memorySize, evict oldest
    }
    
    func getAttentionMask() -> MLXArray {
        // Build causal mask with sliding window
        // Tokens older than windowSize are masked out
    }
}
```

#### 10.2 Model Detection
Some models natively support sliding window attention (Mistral, etc.). Detect this from model config:
1. Check model's `sliding_window` config parameter
2. If present, use native sliding window size
3. If absent, use configured default (4096 tokens)

#### 10.3 Integration
**File to modify:** `Sources/Inference/MLXGenerationEngine.swift`

During attention computation:
1. Use sliding window KV cache when enabled
2. Build attention mask that only attends to recent tokens
3. Position IDs continue incrementing (don't reset)

### Files to Modify
- `Sources/Inference/KVCacheStore.swift` — Add sliding window cache
- `Sources/Inference/MLXGenerationEngine.swift` — Use sliding window attention
- `Sources/LLMServerModels/ServerConfig.swift` — Configuration

### Tests Required
- Unit: Sliding window eviction correctness
- Unit: Attention mask covers only window
- Integration: Generation quality with sliding window vs full cache

---

## Additional Optimizations (Lower Priority)

### A. Permuted V Cache
**Impact:** LOW-MEDIUM | **Effort:** LOW

Ollama permutes V tensors during cache storage to avoid `Contiguous()` call during attention. If MLX benefits from memory layout optimization, permute V tensors when storing and use the permuted layout directly in attention computation.

### B. Cache Padding to Token Boundaries
**Impact:** LOW-MEDIUM | **Effort:** LOW

Ollama pads cache operations to 256-token boundaries for better GPU kernel performance. If MLX kernels benefit from aligned memory access, pad KV cache allocations to power-of-2 boundaries.

### C. Grammar-Constrained Sampling
**Impact:** MEDIUM | **Effort:** MEDIUM

When `response_format: { type: "json_object" }` is specified, constrain sampling to produce valid JSON. Ollama converts JSON schema → BNF grammar → constrained sampling. Implement a simplified version that biases sampling toward JSON-valid tokens.

### D. NUMA-Aware Thread Placement
**Impact:** LOW (macOS-specific) | **Effort:** LOW

On multi-socket systems, pin threads to the same NUMA node as the GPU. Not applicable to Apple Silicon (unified memory, no NUMA), but worth documenting for potential Linux port.

### E. Request Coalescing for Identical Prompts
**Impact:** MEDIUM | **Effort:** MEDIUM

When multiple requests arrive with identical prompts, coalesce them into a single generation and fan out the results. Useful for scenarios where multiple clients request the same model with the same prompt.

---

## Implementation Order Recommendation

| Phase | Optimizations | Rationale |
|-------|--------------|-----------|
| **Phase 1** (Quick Wins) | #5 Token Repeat Detection, #8 Skip Logits, #9 Graph Reservation, #7 Request Queue Headers | Low effort, immediate impact, no architectural changes |
| **Phase 2** (Memory) | #3 KV Cache Quantization, #6 Model Warm Pool, #10 Sliding Window Cache | Reduces memory pressure, enables more concurrent slots |
| **Phase 3** (Throughput) | #1 Prompt Caching, #2 Continuous Batching | Highest impact on throughput, requires significant changes |
| **Phase 4** (Latency) | #4 Async Pipeline | Overlaps CPU/GPU, reduces per-token latency |

---

## Reference: Ollama Source Files

| Optimization | Ollama File(s) |
|-------------|----------------|
| Continuous Batching | `runner/llamarunner/runner.go`, `runner/ollamarunner/runner.go` |
| KV Cache Quantization | `envconfig/config.go`, `llm/server.go` |
| Prompt Caching | `runner/llamarunner/cache.go` |
| Sliding Window Cache | `kvcache/causal.go` |
| Model Scheduler | `server/sched.go` |
| Memory Layout | `llm/server.go` (`createLayout`, `assignLayers`) |
| Async Pipeline | `runner/ollamarunner/runner.go` (`forwardBatch`, `computeBatch`) |
| Graph Reservation | `runner/ollamarunner/runner.go` (`reserveWorstCaseGraph`) |
| Flash Attention | `ml/backend/ggml/ggml.go` (`ScaledDotProductAttention`) |
| Cache Defragmentation | `kvcache/causal.go` (`findLocs`, `Remove`, `CopyPrefix`) |

## Reference: Our Source Files

| Component | Our File(s) |
|-----------|-------------|
| Generation Engine | `Sources/Inference/MLXGenerationEngine.swift` |
| Generation Backend | `Sources/Inference/MLXGenerationBackend.swift` |
| Model Runtime/Scheduler | `Sources/Inference/ModelRuntime.swift` |
| KV Cache Store | `Sources/Inference/KVCacheStore.swift` |
| Runtime Config | `Sources/Inference/RuntimeConfig.swift` |
| Stream Accumulator | `Sources/Inference/StreamAccumulator.swift` |
| Server Config | `Sources/LLMServerModels/ServerConfig.swift` |
| HTTP Request Handler | `Sources/ServerCore/RequestHandler.swift` |
| Router | `Sources/ServerCore/Router.swift` |
| SSE Streaming | `Sources/ServerCore/SSEStream.swift` |
| JSON Coding Pool | `Sources/LLMServerModels/JSONCoding.swift` |
