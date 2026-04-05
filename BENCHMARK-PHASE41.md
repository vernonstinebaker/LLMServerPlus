# Benchmark: Phase 4.1 Prefix Cache

Measures the TTFT improvement from Phase 4.1's extended prefix cache key,
which incorporates conversation-history tokens into the cache key so that
identical stateless requests reuse a stored KV cache.

## Test design

Sending the **exact same single-turn request twice** to a local MLX model:

- Model: `mlx-community/Qwen3.5-9B-MLX-4bit`
- Script: `Scripts/benchmark/demo_phase41.py`
- Prompt (120 token user message): "Explain the difference between a
  transformer architecture and a state-space model like Mamba…"
- `max_tokens`: 120, `temperature`: 0, `stream`: true
- No `session_id` (stateless)
- 3 s pause between requests (background disk write can complete)
- Server: `LLMServerPlusUI.app` built from Xcode, port 5801

Request 1 is expected to miss (cache cold). Request 2 is expected to hit
(cache populated by request 1's generation).

## Result

| Request | TTFT    | Cache event |
| ------- | ------- | ----------- |
| 1       | 2677 ms | miss        |
| 2       |  860 ms | **hit**     |

**TTFT reduction: 68% (2677 ms → 860 ms)**

## Bugs found and fixed (commit 068f443b)

Three independent bugs had to be fixed before the counter and TTFT both
confirmed a genuine cache hit.

### Bug 1 — warmup task corrupted extended-hash prefix caches

**File**: `Sources/Inference/MLXGenerationBackend.swift`

`scheduleWarmupIfNeeded` was called even when `prefixTokens` was non-empty
(i.e., when Phase 4.1 had computed an extended hash covering real message
tokens). The background warmup task runs `buildPrefixCache` which always uses
`system + user("Hi")`, a completely different token sequence. Because both the
in-request store (line 292) and the warmup task (line 536) write to the same
hash key, whichever ran last won. The background task (`.background` priority)
could overwrite the correct full-context KV cache with the shallow `"Hi"` KV
cache.

**Fix**: added `prefixTokens.isEmpty` to the `scheduleWarmupIfNeeded` guard.
Warmup is now only scheduled when `prefixTokens` is empty — that is, when the
base system-only hash matches what `buildPrefixCache` would generate anyway.

### Bug 2 — getPrefixCache only checked SSD, ignored in-memory entries

**File**: `Sources/Inference/KVCacheStore.swift`

`getPrefixCache` required `entry.ssdPath != nil && FileManager.fileExists(…)`.
The `saveToDisk` call inside `putPrefixCache` is a background `Task.detached`,
so the file may not exist when request 2 arrives seconds later. Meanwhile,
`putCache` (called synchronously by `putPrefixCache`) had already stored the
cache in `entry.cache`, but `getPrefixCache` never consulted it.

**Fix**: rewrote `getPrefixCache` to check `entry.cache` first (in-memory hit),
then fall back to SSD — mirroring the existing `getCache` pattern.

**New test**: `"getPrefixCache returns in-memory entry before disk write
completes"` in `Tests/InferenceTests/KVCacheStoreTests.swift`.

### Bug 3 — isVLM flag blocked prefix caching for all multimodal models

**File**: `Sources/Inference/MLXGenerationBackend.swift`

`isVisionModel()` returns `true` for `Qwen3.5-9B` because its `config.json`
contains `vision_config` and `image_token_id`. The `isVLM` flag on `ModelEntry`
was used at three sites to skip the entire prefix-cache path. This meant that
no prefix cache was ever stored or read for this model, regardless of whether
the request actually contained images.

The 68% TTFT improvement seen before this fix was therefore **not** KV cache
reuse — it was pure GPU warm-up (model already resident in VRAM from request 1).

**Fix**: computed `requestHasImages = messages.contains { !$0.imageURLs.isEmpty }`
and replaced `!entry.isVLM` with `!requestHasImages` at the three prefix-cache
sites. The `isVLM` flag is still used for model loading (`VLMModelFactory` vs
`loadModelContainer`) — that is unchanged. Text-only requests to multimodal
models now participate in prefix caching normally.

## Verification

After all three fixes, `demo_phase41.py` reports:

```
Cache hits this run: 1  misses: 1
PASS: Phase 4.1 prefix cache hit confirmed on request 2
```

`swift build`, `swift test`, `swiftlint --strict`, and `swiftformat --lint`
all pass clean.
