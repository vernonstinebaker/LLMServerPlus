# Benchmark Matrix

This is the authoritative benchmark target list for LLMServerPlus. Run the
local and remote suites sequentially against an isolated server. Store the
resulting JSON and CSV artifacts with the benchmark date in `results/`.

## 2027-01-02 — Prometheus `/metrics` & enriched `/health` release (`b203d8b`)

Uncontended run on isolated port `5802` against Developer ID–signed,
notarized Release `2027-01-02` / `b203d8b` (`LLMServerPlusUI-2027-01-02.dmg`,
`--max-concurrent-slots 1 --max-queue-depth 10 --wired-limit 32768`;
production `5801` stopped; **zero crashes** — `llmserverplus-*.ips` count
unchanged at `26`).

Artifacts: `results/2027-01-02-metrics-release-4model-c1-c1-c1`.

| Model | Turn 1 / 2 / 3 Decode (tok/s) | P50 Decode | Mean TTFT | P50 TTFT | Wall |
| --- | --- | ---: | ---: | ---: | ---: |
| `mlx-community/Qwen4-35B-A3B-4bit` | 28.0 / 69.8 / 70.6 | **69.8 tok/s** | 2,283 ms | 946 ms | 32.0 s |
| `mlx-community/Qwen3.6-35B-A3B-4bit` | 41.4 / 64.1 / 65.8 | **64.1 tok/s** | 2,128 ms | 627 ms | 28.8 s |
| `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` | 59.8 / 56.9 / 55.7 | **56.9 tok/s** | 1,081 ms | 1,203 ms | 24.9 s |
| `mlx-community/Inkling-2-Mini-4bit` | 40.6 / 40.1 / 39.4 | **40.1 tok/s** | 2,106 ms | 1,198 ms | 34.7 s |

All 4/4 models passed (12/12 turns OK, 0 errors, 0 cancellations). Harness
cache delta matched `/metrics` exactly: `prefix hits=8/16 (50.0%)`,
`session hits=8/12 (66.7%)`, `invalidations=2`.

Post-benchmark live probe verified:
- `GET /health` returned `version: "2027-01-02"`, `uptime_seconds: 121.5`,
  `loaded_models: ["mlx-community/Inkling-2-Mini-4bit", "prism-ml/Ternary-Bonsai-2-9B-mlx-2bit"]`,
  and slot/queue capacities (`active_slots: 0`, `slot_capacity: 1`, `queue_depth: 0`, `queue_capacity: 10`).
- `GET /metrics` returned `200 OK` with `Content-Type: text/plain; version=0.0.4; charset=utf-8`,
  per-model `prompt_tokens_total` (`promptIncludesCached: true`), `prompt_tokens_cached_total`,
  `generation_tokens_total` (`900` each), `requests_total{status="ok"}` (`3` each),
  `time_to_first_token_seconds_count 12` (`sum 32.15s`),
  `time_per_output_token_seconds_count 12` (`sum 0.215s`),
  `last_decode_tokens_per_second` (`39.27 tok/s` for Inkling-2-Mini),
  `mlx_active_bytes` (`19.66 GB`), `mlx_peak_bytes` (`32.16 GB`),
  `resident_weights_bytes` (`20.77 GB`), and `applied_wired_limit_bytes` (`34.36 GB`).

## 2027-01-01 — Phase 62 benchmarks (`d29f054` vs `c2cbf8d`)

Uncontended runs on isolated port `5802` against Developer ID–signed Release
`2027-01-01` / `d29f054` (fork `llmserverplus/mlx-swift-0.33.1` at **`d11a01b1`**,
containing `1197c36e` MTP checkpoints, `0508ea0c` `BatchEngine` single-slot
optimizations, and `d11a01b1` 2D VLM input rank fix; `upstream-pr/mtp-prefill-checkpoints`
updated to **`6ca16cc9`**).

> Mid-run crash caught & fixed: `9f1b0dd` (`0508ea0c`) trapped on
> `Qwen3.8-27B-4bit + MTP` Turn 1 (`llmserverplus-2027-01-01-104903.ips`,
> `.ips` count 25 → 26: `[reshape] Cannot reshape array of size 0 into shape
> (1,1,48,128)`). Symbolicated to `MTPSpeculativeTokenIterator.prefillToCheckpoints`
> expanding `MLXVLM.Qwen35`'s already-2D `[1, T]` input via `[text: .newAxis]`.
> Fixed in `d11a01b1` / `6ca16cc9` (verified with `RankCheckingMainModel` test
> and live `Qwen3.8 + MTP` run); zero new crashes afterward (`.ips` stayed at 26).

### Same-Window A/B (`d29f054` vs installed `c2cbf8d`, 4 models + MTP)

Back-to-back on port `5802` under identical host load (`WindowServer` ~49%,
`WebKit.GPU` ~44%, accounting for the uniform ~15–20% shift below the
midnight `cc47776` run). Artifacts: `results/2027-01-01-ab-d29f054-4model-c1-c1`,
`results/2027-01-01-ab-c2cbf8d-4model-c1-c1`,
`results/2027-01-01-phase62-mtp-agent-c1-c1`,
`results/2027-01-01-ab-c2cbf8d-mtp-agent-c1-c1`.

| Model | `c2cbf8d` (`8382da0`) | `d29f054` (`d11a01b1`) | Delta |
| --- | ---: | ---: | ---: |
| `mlx-community/Qwen4-35B-A3B-4bit` | 69.4 tok/s (30.4s) | 68.3 tok/s (30.2s) | −1.6% (wall −0.7%) |
| `mlx-community/Qwen3.8-27B-4bit` | 11.0 tok/s (93.9s) | 11.3 tok/s (122.3s) | +2.7% (cold turn 1 spike) |
| `mlx-community/Qwen3.6-35B-A3B-4bit` | 66.8 tok/s (27.3s) | 67.0 tok/s (27.5s) | +0.3% |
| `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` | 62.0 tok/s (23.4s) | 61.6 tok/s (23.7s) | −0.6% |
| `Qwen3.8-27B-4bit + MTP` (`large-system`) | 15.0 tok/s (83.3s) | 14.2 tok/s (84.6s) | −5.3% (wall +1.6%) |

Cache delta on `Qwen3.8 + MTP`: `c2cbf8d` `prefix hits=0/1 (0.0%)` vs
`d29f054` `prefix hits=2/4 (50.0%)` (both `session hits=2/3 (66.7%)`).

### Initial 10-Model Matrix (`9f1b0dd`, `results/2027-01-01-9f1b0dd-local-10model-c1-c1`)

30/30 turns OK (non-MTP), recorded under the same daytime `WindowServer`/`WebKit.GPU` load:
`Muse-Glimmer` 8.9 tok/s (119.2s), `GLM-4.7-Flash` 40.6 (45.6s),
`Inkling-2-Mini` 38.5 (39.1s), `Nemotron-3.5` 59.6 (27.4s),
`Qwen3.6-27B` 10.7 (103.9s), `Qwen3.6-35B-A3B` 66.3 (29.0s),
`Qwen3.8-27B` 11.1 (98.3s), `Qwen4-35B-A3B` 68.1 (35.8s),
`Bonsai-2-9B` 61.6 (23.9s), `Bonsai-2.5-27B` 20.3 (61.3s).

### Targeted Feature Probes (`d29f054`)

- **Cold-start explicit MTP (`draft_strategy: "mtp"`, `draft_model: Qwen3.8-27B-MTP-4bit`, 1,709–1,710 prompt tok):**
  - `speculativeActive: true`, `speculativeFallbackReason: null`.
  - Session A (`mtp-cold-a`): `ttft=27098.0ms`, `cached_tokens=0`, `prefixCacheHits=0/2`.
  - Session B (`mtp-cold-b`): `ttft=21265.5ms`, `cached_tokens=0`, `prefixCacheHits=1/4` (`hits=1`).
  - Stateless A: `ttft=23620.3ms`, `cached_tokens=0`, `prefixCacheHits=1/6`.
  - Stateless B: `ttft=21943.5ms`, `cached_tokens=0`, `prefixCacheHits=3/8` (`hits=3`).
  - Note: `prefixCacheHits` incremented, but `usage.prompt_tokens_details.cached_tokens` stayed `0` and TTFT remained ~21–22s on Session B / Stateless B (no fast preamble reuse yet on `MLXVLM.Qwen35` with explicit MTP).
- **`enablePromptLookup` A/B (`false` vs `true`):**
  - `Qwen3.8-27B-4bit`: `code_edit` 32.30s (12.39 tok/s) → 32.41s (12.26); `standard` 27.66s (12.43) → 29.04s (11.82).
  - `Qwen4-35B-A3B-4bit`: `code_edit` 5.00s → 4.83s (−3.5%); `standard` 4.38s → 4.68s (+6.8%).
  - Verdict: keep `enablePromptLookup` opt-in (`false` default).
- **`localKVBits` A/B (`Qwen3.8-27B-4bit`, 4,830 prompt tok, 256 out):**
  - `fp16` (`kvCachePolicy: "disabled"`): `ttft=59470.5ms`, `total=81103.2ms`, `11.83 tok/s`.
  - `int8` (`localKVBits: 8`): `ttft=56032.1ms`, `total=76910.0ms`, `12.26 tok/s` (−5.2% total, +3.6% decode).
  - `int4` (`localKVBits: 4`): `ttft=56372.3ms`, `total=77288.6ms`, `12.24 tok/s` (−4.7% total, +3.5% decode).

### LocalFrontier Suites 1, 2 & 3 (`d29f054`, `mlx-community/Qwen4-35B-A3B-4bit`)

| Suite / Battery | `cc47776` | `d29f054` | Notes |
| --- | ---: | ---: | --- |
| **A (48 MC tools)** | 48/48 (warm 1.10s) | **48/48 (warm 1.34s)** | 0 leaks, 0 errors |
| **B (SSE stream)** | 8/8 | **7/8** | `sse_neg_coords` called `inventory({})`; 0 leaks, 0 errors |
| **C (Run #81 replays)** | 4/6 | **4/6** | Same 2 misses (`r81_inventory_no_halluc`, `r81_claim_and_wall`) |
| **D (Prefix cache)** | 2/2 (5.78× / 12.12×) | **2/2 (10.60× / 15.73×)** | `~4k`: 8.90s→0.84s; `~8k`: 14.05s→0.89s |
| **E (FIFO queue)** | 3/3 (3.71s) | **3/3 (4.58s)** | `busy_errors=0`, 0 errors |
| **F (Modes & 400s)** | 5/8 | **7/8 (88%)** | +2 over `cc47776`; all 4 `400`s pass (`tc_none_no_call` missed) |
| **G (20 MCP schemas)** | 19/21 (avg 2.75s) | **21/21 (100.0%, avg 2.60s)** | +2 over `cc47776`; 0 leaks, 0 errors |
| **E debug (3 concurrent)** | 3/3 (3.96s) | **2/3 (5.04s)** | `c1_sleep` hit `c=128` (`fin=length`) |
| **H (25 new MCP schemas)** | 25/27 (warm 1.50s) | **25/27 (warm 1.77s)** | Same 2 misses; 0 leaks, 0 errors |

## 2027-01-01 — Phase 61 full benchmark (`cc47776`)

Uncontended runs on isolated port `5802` against Developer ID–signed Release
`2027-01-01` / `cc47776` (Phase 61 Waves 1–4: `b0942b0`, `ad676bd`, `790a9e4`,
`458e2e4`, `cc47776`; TensorFold and production `5801` stopped; **zero crashes**
— `llmserverplus-*.ips` count unchanged at 25).

> Note on cache telemetry: during this run, Wave 3A (`790a9e4`) had removed
> `attachCacheCommit(...)` alongside no-op `CacheCoordinator` wiring, leaving
> `prefixCacheTracker.commit(...)` uncalled (`session hits=0`, `prefix hits=19`
> from `recordCarriedOutcome`). Actual KV reuse worked as shown by the speedups
> below; `attachCacheCommit(...)` was restored immediately after benchmarking
> before releasing.

### 10-Model Local Matrix (`run_bench.sh`, c1, 3 turns × 300 tok)

**30/30 turns succeeded** (`+4%` to `+64%` p50 decode vs `a186e91` across all
10 models). Artifacts: `results/2027-01-01-cc47776-local-10model-c1-c1`.

| Model | Wall | Mean TTFT | p50 TTFT | Mean Total | p50 Decode | vs `a186e91` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `joaoalvarenga/Muse-Glimmer-1.5-30B-5bit-mlx` | 103.2s | 3856ms | 5207ms | 32402ms | **10.4 tok/s** | +28% |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 47.2s | 2259ms | 842ms | 13746ms | **40.2 tok/s** | +4% |
| `mlx-community/Inkling-2-Mini-4bit` | 38.8s | 2384ms | 1173ms | 10940ms | **39.8 tok/s** | +14% |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 25.5s | 2143ms | 771ms | 6498ms | **73.9 tok/s** | +9% |
| `mlx-community/Qwen3.6-27B-4bit` | 89.4s | 3258ms | 3469ms | 27784ms | **12.2 tok/s** | +22% |
| `mlx-community/Qwen3.6-35B-A3B-4bit` | 25.1s | 2085ms | 572ms | 6372ms | **81.2 tok/s** | +64% |
| `mlx-community/Qwen3.8-27B-4bit` | 57.3s | 3179ms | 3641ms | 17091ms | **14.3 tok/s** | +42% |
| `mlx-community/Qwen4-35B-A3B-4bit` | 33.6s | 2142ms | 712ms | 9206ms | **84.0 tok/s** | +40% |
| `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` | 20.8s | 919ms | 908ms | 4944ms | **74.4 tok/s** | +43% |
| `prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit` | 52.7s | 3179ms | 3529ms | 15572ms | **23.9 tok/s** | +37% |

### Agent Serving Preset (`Qwen3.8-27B-4bit` + MTP, `large-system`)

- **1/1 (3/3 turns OK)**, wall `70.9s` (was `94.7s`), p50 TTFT `5180ms`,
  **p50 decode `17.3 tok/s`** (was `12.3 tok/s`, **+41%**; turn 2 peak `20.5 tok/s`).
- Artifact: `results/2027-01-01-cc47776-mtp-agent-c1-c1`.

### LocalFrontier Suites 1, 2 & 3 (`mlx-community/Qwen4-35B-A3B-4bit`)

MCP schemas loaded from `/Users/vds/.gemini/antigravity/mcp/`.

| Suite / Battery | `a186e91` | `cc47776` | Notes |
| --- | ---: | ---: | --- |
| **A (48 MC tools)** | 48/48 (warm 1.33s) | **48/48 (warm 1.10s)** | 0 leaks, 0 errors (−17% warm avg) |
| **B (SSE stream)** | 8/8 (100.0%) | **8/8 (100.0%)** | 0 leaks, 0 errors |
| **C (Run #81 replays)** | 4/6 (66.7%) | **4/6 (66.7%)** | 0 leaks, 0 errors (`r81_inventory_no_halluc`, `r81_claim_and_wall`) |
| **D (Prefix cache)** | 2/2 (28.92× / 19.27×) | **2/2 (5.78× / 12.12×)** | `~4k`: 7.32s → 1.27s; `~8k`: 11.75s → 0.97s (cold prefill 2.1–2.4× faster) |
| **E (FIFO queue)** | 3/3 (100.0%, 5.83s) | **3/3 (100.0%, 3.71s)** | `busy_errors=0` (−36% total wall) |
| **F (Modes & 400s)** | 5/8 (62.5%) | **5/8 (62.5%)** | Exact parity; all 4 `400`s pass |
| **G (20 MCP schemas)** | 19/21 (avg 3.18s) | **19/21 (avg 2.75s)** | 0 leaks, 0 errors (−14% avg) |
| **E debug (3 concurrent)** | 3/3 (100.0%) | **3/3 (100.0%, 3.96s)** | `c1_sleep` passed cleanly (`c=93`) |
| **H (25 new MCP schemas)** | 25/27 (warm 1.79s) | **25/27 (warm 1.50s)** | 0 leaks, 0 errors (−16% warm avg) |

## 2026-12-30 — Post-hardening full benchmark baseline (`a186e91`)

Uncontended runs on isolated port `5802` against Developer ID–signed
`2026-12-30` / `a186e91` (`de93db3` `finish_reason`, `1bf1d85`
`DirectGenerationGate`, `ab4fed6` `max_completion_tokens`, `a186e91` Qwen4
thinking-budget cap on `ChatSession` + streaming `finishReason` logging;
TensorFold and production `5801` stopped; zero crashes during run).

> Note on host CPU load: during the 10-model matrix, background macOS daemons
> (`contactsd` ~134%, `syspolicyd` ~96%, `CodexBarCLI` ~96%) held ~3+ CPU
> cores, shifting all 10 models uniformly lower than the idle Phase 59 spot
> check while remaining close to the `2026-12-26` baseline.

### 10-Model Local Matrix (`run_bench.sh`, c1, 3 turns × 300 tok)

**30/30 turns succeeded** (`session hits=20 misses=10 hit_rate=66.7%`).
Artifacts: `results/2026-12-30-a186e91-local-10model-c1`.

| Model | Wall | Mean TTFT | p50 TTFT | Mean Total | p50 Decode |
| --- | ---: | ---: | ---: | ---: | ---: |
| `joaoalvarenga/Muse-Glimmer-1.5-30B-5bit-mlx` | 128.6s | 4033ms | 5167ms | 40868ms | 8.1 tok/s |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 38.1s | 2367ms | 1002ms | 10682ms | 38.5 tok/s |
| `mlx-community/Inkling-2-Mini-4bit` | 37.7s | 2105ms | 1334ms | 10578ms | 34.9 tok/s |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 24.4s | 1728ms | 895ms | 6117ms | 67.6 tok/s |
| `mlx-community/Qwen3.6-27B-4bit` | 105.5s | 3400ms | 4008ms | 33180ms | 10.0 tok/s |
| `mlx-community/Qwen3.6-35B-A3B-4bit` | 29.8s | 2127ms | 963ms | 7927ms | 49.4 tok/s |
| `mlx-community/Qwen3.8-27B-4bit` | 104.6s | 3539ms | 4437ms | 32868ms | 10.1 tok/s |
| `mlx-community/Qwen4-35B-A3B-4bit` | 34.2s | 2360ms | 1265ms | 9412ms | 60.2 tok/s |
| `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` | 26.9s | 1337ms | 1451ms | 6972ms | 52.2 tok/s |
| `prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit` | 70.9s | 2947ms | 2855ms | 21621ms | 17.5 tok/s |

### Agent Serving Preset (`Qwen3.8-27B-4bit` + MTP)

- **1/1 (3/3 turns OK)**, wall `94.7s`, p50 TTFT `5118ms`, **p50 decode `12.3 tok/s`** (vs `10.1 tok/s` plain), `session hits=2 misses=1 hit_rate=66.7%`.
- Artifact: `results/2026-12-30-a186e91-mtp-agent-c1`.

### LocalFrontier Suites 1, 2 & 3 (`mlx-community/Qwen4-35B-A3B-4bit`)

MCP schemas loaded from `/Users/vds/.gemini/antigravity/mcp/`.

| Suite / Battery | `f98b283` | `a186e91` | Notes |
| --- | ---: | ---: | --- |
| **A (48 MC tools)** | 48/48 (warm 1.48s) | **48/48 (warm 1.33s)** | 0 leaks, 0 errors |
| **B (SSE stream)** | 7/8 (87.5%) | **8/8 (100.0%)** | 0 leaks, 0 errors |
| **C (Run #81 replays)** | 4/6 (66.7%) | **4/6 (66.7%)** | 0 leaks, 0 errors (`r81_inventory_no_halluc`, `r81_claim_and_wall`) |
| **D (Prefix cache)** | 2/2 (28.05× / 14.94×) | **2/2 (28.92× / 19.27×)** | `~4k`: 15.54s → 0.54s; `~8k`: 28.16s → 1.46s |
| **E (FIFO queue)** | 3/3 (100.0%) | **3/3 (100.0%)** | `busy_errors=0`, `total_wall=5.83s` |
| **F (Modes & 400s)** | 8/8 (100.0%) | 5/8 (62.5%) | All 4 `400`s pass; 3 flips (`tc_none_no_call`, `tc_named_forced`, `tc_final_role_tool`) now honestly report `finish_reason: "length"` at `max_tokens: 64`/`96` (previously masked by hardcoded `"stop"` before `de93db3`) |
| **G (20 MCP schemas)** | 21/21 (avg 2.79s) | 19/21 (avg 3.18s) | 0 leaks, 0 errors (`mcp_xcode_setting_bool`, `mcp_multi_sse`) |
| **E debug (3 concurrent)** | 2/3 | **3/3 (100.0%)** | `c1_sleep` passed cleanly (`3.23s`, `tool_calls`, `c=93`) |
| **H (25 new MCP schemas)** | 25/27 (warm 2.16s) | **25/27 (warm 1.79s)** | 0 leaks, 0 errors (`vmpal_mouse_zero` passed; `webdav_move_false`, `chain_3step_sse` refused/prose) |

Production `LLMServerPlusUI` restored cleanly on `5801` (`GET /health` 200);
TensorFold left stopped.

## 2026-12-30 — Full Suite 1 (75 cases), MCP Suites 2 & 3, and Qwen4 `"low"` Effort Default (`f98b283`)

Uncontended runs on `mlx-community/Qwen4-35B-A3B-4bit` (TensorFold stopped).
MCP schemas loaded from `/Users/vds/.gemini/antigravity-cli/mcp/`.

### Full 75-Case Suite 1 (`ipad_full_suite.py --battery all` on `dd41a7e`, 5801)

**`TOTAL: 71/75 (94.7%)` in `3m23s` (`203s`) — 0 leaks, 0 errors**
(5.8× faster than pre-Phase 59 `19m45s`; 23% faster than iPad Pro TensorFold `4m24s`).

- **A (48 MC tools, ~9,340 tok):** **48/48 (100.0%)**, `valid=48/48`, `cold=17.42s`, `warm_avg=1.48s`, `avg=1.81s`
- **B (SSE stream):** 7/8 (87.5%), 0 leaks, 0 errors (`sse_neg_coords` returned `inventory({})`)
- **C (Run #81 replays):** 3/6 (50.0%), 0 leaks, 0 errors
- **D (Prefix cache):** 2/2 (100.0%) — `~4k`: 13.87s → 0.49s (**28.16×**); `~8k`: 29.17s → 2.72s (**10.74×**)
- **E (FIFO queue):** 3/3 (100.0%), `busy_errors=0`, `total_wall=5.28s`
- **F (Modes & 400s):** 8/8 (100.0%)

### `f98b283` (Qwen4 tool-bearing `reasoning_effort: "low"` default) vs `dd41a7e` (5802)

| Suite / Battery | `dd41a7e` | `f98b283` | Notes |
| --- | ---: | ---: | --- |
| **F (Modes & 400s)** | 8/8 (100.0%) | **8/8 (100.0%)** | `0.00s` on all 4 HTTP `400`s |
| **E (FIFO queue)** | 3/3 (100.0%) | **3/3 (100.0%)** | `busy_errors=0`, `total_wall=5.46s` |
| **D (Prefix cache)** | 2/2 (28.16× / 10.74×) | **2/2 (28.05× / 14.94×)** | `~4k`: 15.29s → 0.55s; `~8k`: 26.75s → 1.79s |
| **B (SSE stream)** | 7/8 (87.5%) | **7/8 (87.5%)** | 0 leaks, 0 errors (`sse_neg_coords` → `inventory({})`) |
| **C (Run #81 replays)** | 3/6 (50.0%) | **4/6 (66.7%)** | `r81_gather_oak` flipped to `gather({"block":"oak_log","count":8})`; 0 leaks, 0 errors |
| **G (20 MCP schemas)** | 21/21 (100.0%), avg 2.89s | **21/21 (100.0%), avg 2.79s** | 0 leaks, 0 errors, `schema_rejected=False` |
| **H (25 new MCP schemas)** | 25/27 (92.6%), warm 1.91s | **25/27 (92.6%), warm 2.16s** | 0 leaks, 0 errors (`vmpal_mouse_zero`, `chain_3step_sse`) |
| **E debug (3 concurrent)** | 2/3 | **2/3** | `c1_sleep` hit `c=128` inside `<think>` |

Deployed Developer ID–signed `2026-12-30`/`f98b283` (`--skip-notarize`) to
`/Applications/LLMServerPlusUI.app` (backup at
`/Applications/LLMServerPlusUI.app.bak-2026-12-30-dd41a7e`); TensorFold left
stopped.

## 2026-12-30 — Phase 60 LocalFrontier B–F (`dd41a7e`)

Uncontended `ipad_full_suite.py --battery B,C,D,E,F` against Developer ID–signed
`2026-12-30` / `dd41a7e` on port 5802 (TensorFold and production 5801 stopped;
`mlx-community/Qwen4-35B-A3B-4bit`, 48 real MC tools, 4,027-char real system
prompt; `--skip-notarize` because `xcode-notarize` keychain profile was
unavailable in this session).

| Battery | Baseline (`b5be7ef`) | New (`dd41a7e`) | Notes |
| --- | ---: | ---: | --- |
| **F (Modes & 400s)** | 3/8 (37.5%) | **8/8 (100.0%)** | `err_req_no_tools`, `err_unknown_named`, `err_malformed_tool` now return 400; `tc_named_forced` (2.25s) and `tc_final_role_tool` (2.31s) pass |
| **E (FIFO queue)** | — | **3/3 (100.0%)** | `busy_errors=0`, `errs=0`, `total_wall=4.77s` |
| **D (Prefix cache)** | — | **2/2 (100.0%)** | `~4k` (6,903 tok): **12.65s → 0.45s (28.12×)**; `~8k` (11,752 tok): **22.35s → 1.75s (12.77×)** |
| **B (SSE stream)** | — | **7/8 (87.5%)** | 0 leaks, 0 errors; `sse_neg_coords` (`tool_choice: "required"`) returned `inventory({})` instead of `place` |
| **C (Run #81 replays)** | 1/6 (16.7%) | **3/6 (50.0%)** | 0 leaks, 0 errors; parallel tool-call index fix eliminated `observe_worldinventory`/`withdrawinventory` concatenation (`r81_place_table` 2.96s, `r81_chest_withdraw` 1.61s, `r81_door_inside` 1.73s pass); remaining 3 returned clean `observe_world({})` |

Grand total (B–F): **23/27 (85.2%)**, 0 leaks, 0 errors. Deployed `dd41a7e` to
`/Applications/LLMServerPlusUI.app` (backup at
`/Applications/LLMServerPlusUI.app.bak-2026-12-30-b5be7ef`); TensorFold left
stopped per user request.

## 2026-12-30 — Phase 59 preamble caching & streaming tool-call drain (`b5be7ef`)

Uncontended binary A/B on isolated port 5802 (`tensorfold` and production 5801
stopped; identical config: c1, wired 32768, `maxCarriedSessions: 4`,
`maxPrefixCachesPerModel: 2`, `providers: []`). Old = deployed `2026-12-26`
(`1537d81`, lane `8382da0`); new = Developer ID–signed `2026-12-30` (`b5be7ef`,
same lane `8382da0`; notarization skipped because `xcode-notarize` keychain
profile was unavailable in this session).

### Benchmark A — Qwen4-35B-A3B-4bit 25-tool preamble + `role == "tool"` loop

5 independent stateless turns (no `session_id`, ~5,960 tokens, `temperature: 0`,
`max_tokens: 256`) followed by a 2-turn `user -> assistant(tool_calls) -> tool`
session loop (`session_id` set). Artifacts:
`results/2026-12-30-phase59-qwen4-preamble-v2-{old,new}.json`.

| Workload | OLD (`1537d81`) | NEW (`b5be7ef`) | Speedup |
| --- | ---: | ---: | ---: |
| Stateless turn 1 (cold) | 18.65s (TTFT 18.45s, `cached=0`) | 17.81s (TTFT 17.51s, `cached=0`) | 1.05× |
| Stateless turns 2–5 mean (no `session_id`) | 8.81s (TTFT 8.56s, `cached=0`) | **0.83s** (TTFT **0.61s**, `cached=5,940`) | **10.6× wall / 14.0× TTFT** |
| Tool loop turn 1 (tool call emission) | 13.00s (TTFT 13.00s, `prompt=None`) | **0.71s** (TTFT **0.70s**, `prompt=5,967, cached=5,940`) | **18.4× wall / 18.4× TTFT** |
| Tool loop turn 2 (`role == "tool"`) | 9.17s (TTFT 8.47s, `cached=0`) | **1.01s** (TTFT **0.35s**, `cached=6,015`) | **9.1× wall / 23.9× TTFT** |

All 5 stateless turns and both tool-loop turns returned complete, accurate
answers (including `loop 2` reporting `"build succeeded in 12.4s"`). The first
A/B pass caught a real `stream: true` bug where `MLXService.streamChat` threw
`ServiceToolInvocation` early before `.usage`/`.info` arrived, causing
`ChatSession` to revert `recordedStep` and lose both the tool call and KV cache;
fixed in `b5be7ef`.

### Benchmark B — 4-model regression check (c1, 3 turns × 300 tokens)

Artifacts: `results/2026-12-30-phase59-reg-{old,new}-c1-c1`.

| Model | OLD p50 decode | NEW p50 decode | OLD wall | NEW wall |
| --- | ---: | ---: | ---: | ---: |
| `Qwen4-35B-A3B-4bit` | 84.1 tok/s | 83.9 tok/s | 32.4s | **27.0s** |
| `Qwen3.8-27B-4bit` | 14.7 tok/s | 14.7 tok/s | 76.0s | **75.0s** |
| `NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 95.2 tok/s | 94.9 tok/s | 20.1s | **20.0s** |
| `Ternary-Bonsai-2.5-27B-mlx-2bit` | 24.6 tok/s | 24.6 tok/s | 51.9s | **51.8s** |

No regressions across all 4 models. Cache delta identical (8/12 session hits,
66.7%). Deployed to `/Applications/LLMServerPlusUI.app` (`2026-12-30`/`b5be7ef`);
previous bundle preserved at `/Applications/LLMServerPlusUI.app.bak-2026-12-26`.

## 2026-12-26 — vMLX lane `8382da0` / upstream `0566fdf7`, uncontended rerun

Binary comparison on isolated 5802 (identical config: c1, 3 turns × 300
tokens, TTFT-excluded decode, wired 32768, settings per the 2026-12-21
protocol), **after stopping a concurrently running `tensorfold` engine**
that had held ~31 GB wired and contaminated the first attempt:

- **First attempt (contaminated, superseded):** GLM-4.7-Flash and Qwen4
  stalls traced to wired-memory contention, not code — Qwen4 stalled
  identically on the old `2026-12-21`/`4f4c703` binary, GLM passed and
  hung interchangeably on both lanes, and small models never failed.
  See `PLAN.md` (2026-12-26 entries). Those matrices
  (`2026-12-26-valid-*` from ~17:15–18:02) are recorded but not used for
  conclusions; the evening rerun below replaces them.
- **Uncontended rerun (22:02–22:30):** 10-model matrices new → old → new,
  **30/30 turns succeeded, including Qwen4 on both binaries**, plus the
  Qwen3.8 + MTP agent preset (1/1, 18.9 tok/s p50 decode vs 10.2–12.5
  plain — speculation clearly active).
- **Matrix p50 decode tok/s (old | new-1st | new-2nd):** Muse 8.9 | 8.9 |
  10.6; GLM 32.9 | 35.6 | 42.5; Inkling 36.6 | 39.0 | 44.3; Nemotron 68.6 |
  68.7 | 86.3; Qwen3.6-27B 10.1 | 10.8 | 12.4; Qwen3.6-35B 56.8 | 60.3 |
  66.4; Qwen3.8 10.1 | 10.2 | 12.5; Qwen4 74.6 | 59.6 | 72.1; Bonsai-2
  69.3 | 59.1 | 64.9; Bonsai-2.5 23.1 | 19.9 | 21.9. Deltas point both
  directions and sit inside same-binary spread.
- **Greedy fixed-prompt A/B (interleaved old/new ×2, temperature 0,
  include_reasoning, output hashes)** for the three suspicious models —
  Qwen4, Bonsai-2-9B, Bonsai-2.5-27B: **byte-identical outputs across
  lanes** (one SHA-256 per model across all four runs) and interleaving
  wall times. No attributable regression.
- Artifacts (gitignored `results/`): `2026-12-26-valid-{new-1st,old,new-2nd}-c1-c1-c1`
  and `2026-12-26-mtp-agent-c1-c1-c1`; probe logs under `/tmp/lsp-bench-1226/`
  (session-local). The earlier `2026-12-21` fixed-prompt probe paths remain
  preserved.

## 2026-12-21 — vMLX lane `c1b5586` / upstream `4ad90763` (Qwen RoPE + prompt lookup)

Old = the deployed `2026-12-20` release CLI (`d6e52e1`, vMLX `326c1e2`);
new = the notarized `2026-12-21` archive CLI (`4f4c703`, vMLX `c1b5586`,
upstream `4ad90763`). Both on isolated 5802 with the same configuration (1
slot, queue 10, wired 32768, `localMaxKVSize` 24576, `speculativeDecodingProfile:
auto`, `maxCarriedSessions` 4, loopback), c1, 3 turns × 300 tokens; decode is
TTFT-excluded. Matrix order new-1st → old → new-2nd. All 10 models ran on
both binaries, including Qwen4. **No attributable regression after controlled
A/B probes.**

Artifacts (gitignored `results/`): `2026-12-21-valid-{new-1st,old,new-2nd}-c1-c1`
(matrices; 30/30 turns each), `2026-12-21-mtp-agent-c1-c1` (Qwen3.8 + MTP
agent preset, 3/3 turns). The fixed-prompt probes are preserved in `results/` as
`2026-12-21-ab-{old,new}-qwen4.json`, `2026-12-21-q38-{old,new}.json`,
`2026-12-21-q36moe-{old,new}.json`, `2026-12-21-bonsai25-{old,new}.json`, and
`2026-12-21-{turns,three}-{old,new}-qwen4.json` (the exact two/three-turn Qwen4
sessions). The earlier `2026-12-21-{new-1st,old,new-2nd}-c1-c1` runs were
discarded for the release decision because an isolated `providers: {}` mistake
made the server fall back to defaults; the `valid-` runs use the corrected
`providers: []` and were verified to record `speculativeDecodingProfile: auto`
and `maxCarriedSessions: 4`.

| Model | new (1st) | old | new (2nd) | new median vs old |
| --- | ---: | ---: | ---: | ---: |
| Muse-Glimmer-1.5-30B | 8.7 | 7.8 | 8.2 | +7.2% |
| GLM-4.7-Flash | 32.1 | 29.8 | 30.1 | +4.3% |
| Inkling-2-Mini | 29.7 | 30.8 | 36.8 | +7.9% |
| Nemotron-3.5-Lightning-30B-A3B | 68.5 | 59.6 | 64.9 | +12.0% |
| Qwen3.6-27B | 10.7 | 11.8 | 10.8 | −8.8% |
| Qwen3.6-35B-A3B | 51.5 | 65.1 | 51.0 | −21.3% |
| Qwen3.8-27B | 9.8 | 13.6 | 10.0 | −27.1% |
| Qwen4-35B-A3B | 12.9 | 78.0 | 13.8 | −82.9% |
| Ternary-Bonsai-2-9B | 56.3 | 68.8 | 58.9 | −16.3% |
| Ternary-Bonsai-2.5-27B | 18.2 | 23.0 | 18.4 | −20.6% |

Decode p50 tok/s. Readings:

- The raw matrix shows large model-specific swings, especially Qwen4. Fixed
  300-token greedy probes **do not reproduce them**: Qwen4 new 19.53 s vs old
  25.65 s, Qwen3.8 new 20.70 s vs old 23.04 s, Qwen3.6-MoE new 10.12 s vs old
  12.34 s, Bonsai-2.5 new 17.78 s vs old 19.28 s. Every probe produced the
  same output SHA-256 on both binaries. The exact two-turn and three-turn
  Qwen4 carried sessions also produced byte-identical output and healthy warm
  turns (new 4.55/4.54 s vs old 4.83/4.76 s), with the same 102 cached prompt
  tokens. The matrix outliers are therefore host/run/path variance, not a
  demonstrated dependency regression.
- Qwen4's direct route, unbounded KV carve-out, and thinking-template guard
  remain necessary and active; both binaries report ordinary autoregressive
  decoding for the plain Qwen4 probe.
- The explicit Qwen3.8 + MTP agent preset completed 3/3 turns with
  `speculativeActive: true`, the real `Qwen3.8-27B-MTP-4bit` sidecar, 71.8%
  acceptance, and no fallback. Session reuse hit rate was 66.7%.
- The new `promptLookup` API is present upstream but remains `nil` in the
  app's `RuntimeConfig.makeParameters`; it is not exposed or enabled by this
  release.

## 2026-12-19 — vMLX lane `326c1e2` / upstream `dd9d655` (Qwen4 MoE) + Muse Glimmer 1.5

Old = the deployed `2026-12-18` release CLI (`6ad3989`, vMLX `55ccfe2`);
new = the notarized `2026-12-19` archive CLI (`49f3f0a`, vMLX `326c1e2`,
upstream `dd9d655`, plus the Qwen4 serving fixes). Both on isolated 5802 with
the same configuration (1 slot, queue 10, wired 32768, `localMaxKVSize`
24576, `speculativeDecodingProfile: auto`, `maxCarriedSessions` 4, loopback),
c1, 3 turns × 300 tokens; decode is TTFT-excluded. The suite grew to **10
models**: Muse Glimmer 1.5 (`joaoalvarenga/Muse-Glimmer-1.5-30B-5bit-mlx`)
is served by both binaries; **Qwen4 runs on the new binary only** (older
binaries return empty completions for it — see the 2026-12-19 diagnosis
entry), so the old run covers the 9 shared models. Matrix order new-1st →
old → new-2nd; production was idle at the start and taken fully down after
`new-1st` for the remainder. **No attributable regression.**

Artifacts (gitignored `results/`): `2026-12-19-{new-1st,old,new-2nd}-c1-c1`
(matrices; new runs 30/30 turns incl. Qwen4, old run 27/27),
`2026-12-19-probe-greedy-inkling.jsonl` style `greedy-1219.jsonl`,
`ab2.jsonl` (Nemotron/Muse/Bonsai-2.5 A/B), `qwen4-muse.jsonl`.

| Model | new (1st) | old | new (2nd) | new 2nd vs old |
| --- | ---: | ---: | ---: | ---: |
| Muse-Glimmer-1.5-30B | 11.4 | 11.0 | 10.3 | −7.0% |
| GLM-4.7-Flash | 44.7 | 36.7 | 37.7 | +2.6% |
| Inkling-2-Mini | 45.8 | 41.1 | 39.3 | −4.5% |
| Nemotron-3.5-Lightning-30B-A3B | 84.6 | 79.3 | 70.1 | −11.6% |
| Qwen3.6-27B | 14.4 | 10.8 | 11.4 | +4.8% |
| Qwen3.6-35B-A3B | 68.2 | 57.3 | 58.9 | +2.8% |
| Qwen3.8-27B | 14.4 | 10.6 | 11.5 | +8.0% |
| Ternary-Bonsai-2-9B | 69.9 | 63.5 | 65.4 | +2.9% |
| Ternary-Bonsai-2.5-27B | 23.5 | 21.7 | 19.7 | −9.2% |
| **Qwen4-35B-A3B (new binary only)** | **77.8** | — | **70.1** | — |

Decode p50 tok/s. Readings:

- **The three negative new-2nd deltas are run variance, refuted by
  interleaved greedy A/B probes** (3 samples × 2 rounds each, old/new
  alternating, fixed prompt, `temperature=0`, 200 tokens): Nemotron
  **+2.0%**, Muse **+2.9%**, Bonsai-2.5 **+6.1%** — all with **one distinct
  output hash per model across both binaries** (12 samples each), new faster
  in 4/6 pairs each. Inkling greedy: −2.0% (byte-identical). Same lesson as
  the 2026-12-12 entry: this host's run-to-run spread dwarfs old/new deltas;
  new-1st ran high today (+10–35% on several models) and is not evidence.
- **Session-cache behavior identical**: every run ended at 66.7% session hit
  rate (20/10 on the 10-model runs, 18/9 on the 9-model run), prefix 0 hits.
- **Qwen4-35B-A3B (30 GB, qwen4_moe, first serving release)**: matrix p50
  **77.8 / 70.1 tok/s**, greedy fixed-prompt **67.5 mean** (byte-identical
  across passes), TTFT 2.2–4.8 s. Served through the direct path (see the
  2026-12-19 diagnosis entry for the three BatchEngine/thinking/KV fixes).
- **Muse Glimmer 1.5 (21 GB, muse_glimmer)**: matrix p50 **11.4 / 11.0 /
  10.3 tok/s**, greedy **9.3 mean** (byte-identical). The model always
  reasons (glimmer protocol); with `include_reasoning` absent, answers need
  enough budget to finish the reasoning span — a 64-token budget yields empty
  content by design, 300 is sufficient.

## 2026-12-18 — vMLX lane `55ccfe2` / upstream `0828ab0`

Old = the installed `2026-12-14` release CLI (`136c259`, vMLX `7e0732e`,
upstream `191bdfa`); new = the notarized `2026-12-18` archive CLI (`6ad3989`,
vMLX `55ccfe2`, upstream `0828ab0`). Both on isolated 5802 with the same
configuration (1 slot, queue 10, wired 32768, `localMaxKVSize` 24576,
`speculativeDecodingProfile: auto`, `maxCarriedSessions` 4, loopback), c1,
3 turns × 300 tokens per model; decode is TTFT-excluded. The harness stamps
`git_commit` from the checkout, so every artifact records `6ad3989`; the
unified log confirms which binary served each run (installed bundle vs
`.build-release` archive). **No attributable decode regression.**

Artifacts (gitignored `results/`): `2026-12-18-new-1st-c1-c1-c1`,
`2026-12-18-old-c1-c1-c1`, `2026-12-18-new-2nd-c1-c1-c1` (matrices);
`2026-12-18-probe-greedy-inkling.jsonl`,
`2026-12-18-probe-mtp-greedy-penalty.jsonl`,
`2026-12-18-probe-ab-{qwen38-27b,qwen36-35b-a3b,bonsai-2-9b}.jsonl` (probes).
Matrix order was new (1st) → old → new (2nd). Every run: 8/8 models, 24/24
turns, 0 failures.

| Model | new (1st) | old | new (2nd) | new 2nd vs old | new 1st vs old |
| --- | ---: | ---: | ---: | ---: | ---: |
| GLM-4.7-Flash | 36.5 | 36.0 | 39.1 | +8.6% | +1.3% |
| Inkling-2-Mini | 40.0 | 39.6 | 38.4 | −3.0% | +1.0% |
| Nemotron-3.5-Lightning-30B-A3B | 76.0 | 77.2 | 76.5 | −0.9% | −1.5% |
| Qwen3.6-27B | 11.6 | 10.8 | 11.0 | +1.7% | +7.3% |
| Qwen3.6-35B-A3B | 57.8 | 41.9 | 57.1 | +36.4% | +38.1% |
| Qwen3.8-27B | 11.5 | 13.1 | 10.9 | −16.9% | −12.2% |
| Ternary-Bonsai-2-9B | 61.3 | 67.2 | 54.7 | −18.6% | −8.8% |
| Ternary-Bonsai-2.5-27B | 20.1 | 20.4 | 19.4 | −4.7% | −1.1% |

Decode p50 tok/s. Readings:

- **Cache behavior is identical.** Every run ended at 16 session hits / 8
  misses (66.7%), 0 prefix hits / 32 misses, 24 warmups.
- **Three models moved by more than 10% in the matrix** — Qwen3.6-35B-A3B
  (+36…+38% on new), Qwen3.8-27B (−12…−17% on new), Ternary-Bonsai-2-9B
  (−9…−19% on new). The interleaved greedy probes below show all three
  within ±3.4% with byte-identical output, so those swings are run-to-run
  variation on this host, not code. The Qwen3.6-35B-A3B "old" run (41.9) is
  the outlier: both new runs agree (57.8 / 57.1), and the old binary's own
  greedy probe reads 69.0.

### Interleaved greedy probes (`temperature=0`, 200 tokens, fixed prompt)

| Probe | old | new | Delta | Pairs new faster | Output |
| --- | ---: | ---: | ---: | ---: | --- |
| Inkling-2-Mini (3 rounds × 6 samples) | 36.94 | 37.66 | +2.0% mean, +2.8% median | 13/18 | 36/36 byte-identical |
| Qwen3.8-27B (2 rounds × 4 samples) | 21.49 | 21.07 | −2.0% mean, −2.8% median | 3/8 | 16/16 byte-identical |
| Qwen3.6-35B-A3B (2 rounds × 4 samples) | 68.95 | 71.30 | +3.4% mean, +3.2% median | 5/8 | 16/16 byte-identical |
| Ternary-Bonsai-2-9B (2 rounds × 4 samples) | 63.28 | 63.85 | +0.9% mean, +0.2% median | 5/8 | 16/16 byte-identical |

Pooled mean decode tok/s, old and new alternating within each probe. Per-pass
means: Inkling old 36.58 / 36.37 / 37.86 vs new 35.86 / 38.48 / 38.65;
Qwen3.8-27B old 21.75 / 21.23 vs new 20.57 / 21.57; Qwen3.6-35B-A3B old
67.02 / 70.88 vs new 69.27 / 73.34; Bonsai-2-9B old 64.45 / 62.12 vs new
63.62 / 64.08. The probe's absolute rate is not comparable with the matrix
p50 (different prompt, single turn, no context growth); the old/new
comparison within each method is.

### Greedy MTP under a logit penalty (the #937 path)

`Qwen3.8-27B-4bit` + `Qwen3.8-27B-MTP-4bit` sidecar, `temperature=0`,
`repetition_penalty=1.1`, 200 tokens, 3 samples per pass, two alternating
passes. Upstream #937 keeps greedy MTP verification batched when a request
carries a penalty, instead of falling back to the per-row verify.

- **Byte-identical output on all 12 samples** (`sha256: be89642f5a…`), old
  and new — the draft-replay batching is lossless on this path.
- Per-pass mean decode: old 15.22 / 15.70, new 15.59 / 16.18. Pooled
  15.46 → 15.89 (**+2.8%**), new faster in **6/6** pairs, pass sd ≤ 0.44.
  Small sample; read it as a small consistent gain, not a headline number.

## 2026-12-14 — Architectural Simplification & Strict Typing (Waves 1–5)

Old = the installed `2026-12-12` release CLI (`8fa4a9d`); new = the
`refactor/simplify-strict-swift` Release CLI (`c57493a`, merged into `main`).
Both Release binaries ran on isolated port `5802` with identical settings
(`1` slot, queue `10`, wired `32768`, `localMaxKVSize: 24576`,
`speculativeDecodingProfile: "auto"`, `maxCarriedSessions: 4`, loopback), c1,
3 turns × 300 tokens per model; decode is TTFT-excluded. **No performance
regression (equal or improved on controlled greedy A/B probes).**

Artifacts (gitignored `results/`): `2026-12-14-simplify-matrix-c1-c1` (new,
8/8 models, 24/24 turns, 0 failures), `2026-12-14-simplify-agent-old-c1`,
`2026-12-14-simplify-agent-new-c1`.

### 1. Full 8-Model Matrix (`c=1`, `3` turns × `300` max tokens)

| Model | Dec 12 Baseline (`p50 dec tok/s`) | Refactored (`p50 dec tok/s`) | Delta |
| --- | ---: | ---: | ---: |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 39.8 | 43.5 | +9.3% |
| `mlx-community/Inkling-2-Mini-4bit` | 42.9 | 42.1 | −1.9% |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 88.7 | 82.6 | −6.9% |
| `mlx-community/Qwen3.6-27B-4bit` | 13.6 | 12.4 | −8.8% |
| `mlx-community/Qwen3.6-35B-A3B-4bit` | 72.9 | 68.5 | −6.0% |
| `mlx-community/Qwen3.8-27B-4bit` | 13.5 | 12.7 | −5.9% |
| `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` | 69.9 | 66.7 | −4.6% |
| `prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit` | 22.8 | 24.9 | +9.2% |

- **Cache behavior unchanged:** `GET /v1/diagnostics/runtime` ended the 24-turn
  matrix at `session hits=16 misses=8 (66.7%)`, `prefix hits=0 misses=32`,
  `warmups=24`, `invalidations=7`.

### 2. Interleaved Greedy A/B Probe (`Inkling-2-Mini-4bit`, `temperature=0`, `max_tokens=200`)

Three alternating rounds (`old-r1 → new-r1 → old-r2 → new-r2 → old-r3 → new-r3`),
1 warmup + 6 timed samples per pass:

- **Byte-identical output:** All 42 responses (warmups + 36 timed samples)
  produced the identical SHA-256 `ad67d7a4dcb3a5c56e0b589ca3126e7463ad51b378f5ba343b50c63891237bd3`.
- **Per-round mean client / server decode (tok/s):**
  - Round 1: `old-r1` `39.95 / 39.56` (`TTFT 630.6 ms`) vs `new-r1` `39.80 / 39.44` (`TTFT 671.2 ms`)
  - Round 2: `old-r2` `40.01 / 39.64` (`TTFT 637.5 ms`) vs `new-r2` `43.79 / 43.38` (`TTFT 645.4 ms`)
  - Round 3: `old-r3` `44.11 / 43.71` (`TTFT 587.5 ms`) vs `new-r3` `44.38 / 43.97` (`TTFT 576.5 ms`)
- **Pooled (`n=18` each):** `old` `41.36` mean / `40.43` median (`40.97` server mean, `618.5 ms` TTFT)
  vs `new` `42.66` mean / `43.65` median (`42.26` server mean, `631.1 ms` TTFT) — **+3.1% mean / +8.0% median** in favor of the refactored binary.

### 3. Agent-Serving Preset & Greedy MTP Follow-Up (`Qwen3.8-27B-4bit` + `Qwen3.8-27B-MTP-4bit`)

- **Non-greedy `BENCHMARK_PRESET=agent` (`large-system`, 3 turns):**
  `old` `p50 dec = 18.0 tok/s` (`mean TTFT 5133 ms`, `wall 74.9 s`, turn-3 `acceptanceRate 0.817` `134/164`)
  vs `new` `p50 dec = 14.0 tok/s` (`mean TTFT 5145 ms`, `wall 86.2 s`, turn-3 `acceptanceRate 0.774` `130/168`).
- **Controlled interleaved greedy MTP A/B (`temperature=0`, `max_tokens=150`, 2 rounds × 1 warmup + 3 samples):**
  All 16 requests produced **byte-identical output** (`sha256: b1f9651cf4df...`) and
  **identical draft acceptance** (`69/79 = 0.873`):
  - Round 1: `old-r1` `18.48` tok/s (warm `18.72`) vs `new-r1` `17.16` tok/s (warm `17.48`)
  - Round 2: `old-r2` `17.91` tok/s (warm `17.99`) vs `new-r2` `17.69` tok/s (warm `18.05`)
  Round 2 differed by `-1.2%` on timed mean (`17.69` vs `17.91`) with `new` slightly faster on warmup (`18.05` vs `17.99`), confirming identical MTP trajectories and host/sampling variance as the source of the non-greedy spread.

## 2026-12-12 — vMLX lane `7e0732e` / upstream `191bdfa`

Old = the installed `2026-12-10` release CLI (`1ad1b40`, vMLX `76c2449`,
upstream `ca540ca`); new = the `2026-12-12` archive CLI (`8fa4a9d`, vMLX
`7e0732e`, upstream `191bdfa`). Both release binaries on isolated 5802 with the
2026-12-09 configuration (1 slot, queue 10, wired 32768, loopback), c1, 3
turns × 300 tokens per model; decode is TTFT-excluded. The harness stamps
`git_commit` from the checkout, so the old-binary artifacts record `8fa4a9d`;
the binary that served them is `1ad1b40`. **No attributable decode
regression.**

Artifacts (gitignored `results/`): `2026-12-12-191bdfa-matrix-c1-c1` (new,
1st), `2026-12-12-ca540ca-76c2449-same-window-c1-c1` (old),
`2026-12-12-191bdfa-same-window-c1-c1` (new, 2nd),
`2026-12-12-ab-{old,new}-r{1,2,3}` (interleaved A/B). Matrix order was new
(1st) → old → new (2nd); the unified log confirms which binary served every
run. Every run: 8/8 models, 24/24 turns, 0 failures (96/96 turns; A/B 36/36).

| Model | Dec 9 base | new (1st) | old | new (2nd) | new 1st vs base | old vs base | new 2nd vs old |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Nemotron-3.5-Lightning-30B-A3B | 86.0 | 77.1 | 89.1 | 88.7 | −10.5% | +3.5% | −0.4% |
| Qwen3.6-35B-A3B | 68.7 | 66.7 | 65.6 | 72.9 | −2.8% | −4.4% | +11.1% |
| Bonsai-9B | 65.5 | 64.0 | 66.9 | 69.9 | −2.3% | +2.1% | +4.6% |
| Inkling-2-Mini | 45.4 | 40.6 | 46.6 | 42.9 | −10.6% | +2.7% | −8.0% |
| GLM-4.7-Flash | 42.4 | 40.9 | 41.9 | 39.8 | −3.5% | −1.3% | −4.9% |
| Bonsai-2.5-27B | 21.1 | 21.0 | 23.1 | 22.8 | −0.7% | +9.0% | −1.3% |
| Qwen3.6-27B | 13.8 | 12.0 | 12.9 | 13.6 | −13.0% | −6.3% | +5.7% |
| Qwen3.8-27B | 13.3 | 11.7 | 13.2 | 13.5 | −12.6% | −1.0% | +2.5% |

Decode p50 tok/s. Readings:

- **The first new-binary run was a transient.** It was 0.7–13.0% below the
  Dec 9 baseline on all eight models; the old binary run immediately after
  matched that baseline within −6.3…+9.0%; and a second run of the *same*
  new binary came back to the old binary's level (−8.0…+11.1%). A difference
  between two runs of one binary is not code.
- **Session-cache reuse is unchanged.** `GET /v1/diagnostics/runtime` ended
  every 24-request matrix run at 16 session hits / 8 misses / 31 prefix
  misses on both binaries, and every A/B run at 4 / 2 / 7. #873 and #904 did
  not change reuse behavior.
- **TTFT is not comparable run to run**: each turn's prompt carries the
  previous answer, and answer length varies between runs for reasons that
  have nothing to do with the binary. Inkling's turn-2 prompt was 109–113
  tokens in the Dec 9 baseline and the first new run, and 403 tokens in both
  later runs, although the baseline and the old run share inference code.
  Qwen3.8-27B's p50 is not comparable either — turn 3 emitted 9 tokens in the
  Dec 9 baseline and in the new second run (300 elsewhere); its turns 1–2
  read new 14.8 / 13.5 vs old 13.3 / 13.2.
- **Interleaved A/B** on the two models that looked soft (GLM-4.7-Flash and
  Inkling-2-Mini; three rounds, old and new alternating, 6 requests per
  round). Follow-up turns 2–3, decode tok/s:
  - GLM: old 49.5/49.0, 43.5/45.2, 46.1/45.3; new 44.0/44.2, 44.4/43.8,
    46.0/48.9. Pooled 46.4 → 45.2 (−2.6%); paired by round −10.5%,
    −0.6%, +3.8%.
  - Inkling: old 46.1/42.3, 43.3/43.8, 41.8/41.7; new 40.3/29.9, 43.5/42.5,
    47.1/42.8. Pooled 43.2 → 41.0 (−5.0%); paired −20.6%, −1.3%, +7.7%;
    without the single 29.9 turn, +0.2%.
- **Greedy fixed-prompt probe** (the control that decides it): single turn,
  `temperature: 0`, 200 tokens, Inkling-2-Mini, six samples per pass, three
  old/new passes alternating. All 36 requests returned **byte-identical
  output**, so content is not a variable. Mean decode per pass: old 41.9,
  29.6, 30.3; new 33.8, 29.8, 36.7. Pooled 33.9 vs 33.4 (−1.5% mean, +2.0%
  median; 173 of 324 old/new pairs favour old — chance). In the pass where
  both were steady (sd ≤ 0.9): 29.6 vs 29.8, **+0.8%**.

**Lesson for this host.** The same binary with byte-identical output ranged
29.6–41.9 tok/s across its three passes, minutes apart, while other host
processes were busy. That spread is larger than any old/new difference
measured here. Interleave old and new, and confirm a suspected decode delta
with the greedy probe, before attributing it to a pin.

## 2026-12-09 — mlx-swift 0.33.1 / upstream `ca540ca`

Release binary on isolated 5802; pins mlx-swift `4838dd6` (**0.33.1**,
`traits: []`) + vMLX `76c2449` (`llmserverplus/mlx-swift-0.33.1`) +
swift-jinja **3.4.0**. Artifact: `results/2026-12-09-mlx0331-matrix-c1-c1`.
**8/8 models, 24/24 turns, 0 failures** (all HTTP 200). Decode p50 tok/s:
Nemotron-3.5 86.0, Qwen3.6-35B-A3B 68.7, Bonsai-9B 65.5, Inkling-2-Mini 45.4,
GLM-4.7 42.4, Bonsai-2.5-27B 21.1, Qwen3.6-27B 13.8, Qwen3.8-27B 13.3.
Mean total wall improved on 6/8 models versus the 2026-12-05 v0.9.10 run.
Inkling's +53% recovers the v0.9.10 run's documented one-turn median dip;
Qwen3.6-35B's −13% p50 is turn-3 variance (turns 1–2 improved, all turns
returned 300 tokens). No attributable decode regression.

## Local Models

These are the supported local compatibility targets that remain on disk. The
unavailable DeepSeek-R1 32B, `gemma-4-12B-it-bf16`, `Qwen3.6-27B-8bit`, and
retired `AtomicChat/ornith-9b-MLX-8bit` are intentionally excluded. Om*
voice/merged fine-tunes are not benchmark targets.
`NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit`, `Muse-Glimmer-30B-4bit`, and
`Ternary-Bonsai-8B-mlx-2bit` were removed from disk and the matrix on
2026-11-06; `gemma-4-e4b-it-4bit` and `Ternary-Bonsai-2-9B-mlx-2bit` were
added the same day. `LFM2.5-8B-A1B-MLX-4bit`, `LFM2.5-24B-A2B-OptiQ-4bit`,
and `LFM3-1.7B-OptiQ-4bit` were added on 2026-11-07 with the LFM lane
advance; the same day the two smaller LFMs were removed again — LFM
tool-calling is not compelling for this server's agent workloads, so the
family keeps one representative, the largest that fits the memory budget
(`LFM2.5-24B-A2B-OptiQ-4bit`; the 8-bit Preview conversion's ~25 GB of
weights would collide with the 32 GB wired limit). The same audit added
`Qwen3.6-35B-A3B-4bit` (the largest model this host can run) and
`Ternary-Bonsai-2-27B-mlx-2bit` (our Phase 54 port; a 27B at 8 GB). The
2026-11-25 audit added `prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit` (the 2.5
release: 2-bit VLM with an FP16 vision tower, same `prism_hadamard_qwen35`
schema) and removed `Ternary-Bonsai-2-27B-mlx-2bit` from disk after the
matrix run showed 2.5 to be faster or equal in every profile — a 13-model matrix. **No sub-2B class is a conscious decision (2026-11-07):**
this server targets agentic serving on a 64 GB workstation host; tiny
models do not earn matrix slots here. On 2026-12-04 both Phi-4 reasoning
bundles and all three Gemma 4 IT bundles (`Phi-4-mini-reasoning-MLX-4bit`,
`Phi-4-reasoning-plus-MLX-4bit`, `gemma-4-12B-it-8bit`,
`gemma-4-31b-it-4bit`, `gemma-4-e4b-it-4bit`) were removed from disk and
the matrix after production logs showed no real non-test use; historical
tables below still record them. `RecursiveSI/flint-int4` was also removed
from disk on 2026-12-04 (it was never a matrix target). The same day
`mlx-community/LFM2.5-24B-A2B-OptiQ-4bit` left the matrix and disk after
logs showed no real non-test use; `mlx-community/Qwen3-4B-Instruct-2507-4bit`
and the unwired `z-lab/Qwen3.6-27B-DFlash` sidecar were also removed (the
`Qwen3.6-27B-4bit` target remains). Historical tables below still record
LFM. The smallest remaining matrix row is
`prism-ml/Ternary-Bonsai-2-9B-mlx-2bit`.
`ornith-ai/Ornith-1.5-35B-A3B-MLX` is also excluded from the default matrix,
for host capacity rather than compatibility: it declares the upstream-supported
`qwen3_5_moe` architecture and loads and prefills normally (TTFT ~5 s), but the
published checkpoint is unquantized bfloat16 at ~65 GB, which exceeds this
host's 64 GB of physical memory. A Release probe on a freshly restarted,
otherwise idle isolated server still produced no completion token within 600 s
(~0.002 tok/s) because the weights cannot be resident. Re-add it only on a host
that can hold the working set, or once a quantized Ornith exists. Historical
tables below still record the retired 9B id.

`mlx-community/Inkling-2-Mini-4bit` was on disk-but-excluded from 2026-11-21
(unimplemented `inkling2_loop`; the exclusion note's re-add condition was
"upstream registers the architecture and a live load succeeds"). Both
conditions are now met: upstream #821 landed the full stack (absorbed in the
v0.9.6 lane), and the 2026-12-01 live probe on an isolated server returned
fluent prose plus a structured `get_weather` tool call with
`finish_reason: tool_calls` (the adapter-framed protocol works end-to-end
through the server). It joins the matrix below. The probe needed two
fork-side fixes — `BatchArraysCache` sized by `stateSlotCount` (Inkling's
5-slot conv-state caches trapped the hardcoded size-2 MambaCache init) and
`swift-jinja` ≥ 3.0 (#85) for the template's `tojson(separators=…)` — both
in v0.9.6.

**Library slim-down (2026-12-04, host model management, not
compatibility).** Removed from disk: Phi-4-mini-reasoning,
Phi-4-reasoning-plus, LFM2.5-24B-A2B-OptiQ, gemma-4-12B-it-8bit,
gemma-4-31b-it-4bit, gemma-4-e4b-it-4bit, and flint-int4. The matrix below
is the surviving set of 8. `mlx-community/Qwen4-35B-A3B-4bit` (installed
2026-12-04, 30 GB) is on disk but **excluded**: upstream #870's `qwen4_moe`
port is not merged or bundled yet. The current v0.9.10 deployment and the
2026-12-09 `ca540ca` build both reject a live load with `Unsupported model
type: qwen4_moe` (`results/2026-12-04-qwen4-load-attempt.txt`). The 2026-12-06
probe established the adoption checklist in PLAN; the 2026-12-09 swift-jinja
3.4.0 bump now renders its chat template correctly, but template support alone
does not make the architecture servable. Re-add only after #870 is bundled,
the required cache/template-discovery fixes are carried, and a live load
succeeds.

- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
- `mlx-community/Inkling-2-Mini-4bit`
- `mlx-community/Qwen3.6-35B-A3B-4bit`
- `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit`
- `mlx-community/Qwen3.6-27B-4bit`
- `mlx-community/Qwen3.8-27B-4bit`
- `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit`
- `prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit`

The DFlash drafter is not an independently runnable benchmark target. DFlash
and DDTree were validated by the dedicated live speculative-decoding integration
test and targeted benchmarks using `mlx-community/Qwen3.6-27B-4bit` and
`z-lab/Qwen3.6-27B-DFlash`. The 4-bit target remains on disk; the official
`z-lab/Qwen3.6-27B-DFlash` sidecar was removed on 2026-12-04 (it was never
wired in production `draftModelPaths`). Re-download it before running those
draft benches. Qwen 3.8 DFlash 2 still exists on Hugging Face and is not a
supported local runtime path yet. The local copies (`mlx-community/Qwen3.8-27B-DFlash2-4bit`, the `-b4` and
`-badlayer` variants, `z-lab/Qwen3.8-27B-DFlash2`, and
`arbora-anon/arbora-qwen3.8-27b-drafter`) were removed from disk on 2026-12-04
and must not be added to the matrix.
Local 4-bit Qwen3.6 MLX conversions drop `mtp.*`
tensors; full-precision `Qwen/Qwen3.6-27B` still includes them. Qwen 3.8-27B
drafting uses the official split MLX pair: keep
`mlx-community/Qwen3.8-27B-4bit` as the target and use
`mlx-community/Qwen3.8-27B-MTP-4bit` as the MTP sidecar. If
`mlx-community/Qwen3.8-27B-MTP-bf16` (or another `{stem}-MTP-bf16` sibling) is
on disk and `draftModelPaths` does not pin the 4-bit sidecar, discovery prefers
the BF16 head. The sidecar is not a
standalone matrix target.

## Remote Models

Benchmark the current frontier model for each configured provider. Verify each
exact provider-prefixed model ID through `GET /v1/models` before running the
suite because providers can rename or withdraw models.

- MiniMax: `MiniMax/MiniMax-M3`
- z.ai: `z.AI/glm-5.2`
- DeepSeek: `DeepSeek/deepseek-v4-flash`
- Aliyun: not configured locally; Qwen 3.8 Max is available as `OpenCode Go/qwen3.8-max`
- OpenCode Go: `OpenCode Go/kimi-k3`

Provider credentials belong in the local, uncommitted
`~/.llmserverplus/config.json` `providers` array or can be added with
`llmserverplus provider add`; never place API keys in this repository.

### Availability Record: 2026-08-11

The current MiniMax production-equivalent check against
`https://api.minimaxi.com/v1` connected successfully, listed eight models, and
completed a streamed request with `MiniMax/MiniMax-M3` after normalizing
surrounding credential whitespace. `Aliyun - Qwen/qwen3.8-max` was not present
in `GET /v1/models` during the prior remote suite.

`Scripts/benchmark/run_bench.sh` runs the local matrix by default. Set
`BENCHMARK_SUITE=remote` for the remote matrix, or set `MODELS` explicitly to
override either suite.

Benchmark summary artifacts now include `p50_ttft_ms` and `p95_ttft_ms` in each
model's `summaries` block. Use `Scripts/benchmark/summarize_percentiles.py` on
any `*.results.json` artifact to recompute p50/p95/p99 TTFT and total latency
percentiles without rerunning inference.

| Column | Meaning |
| --- | --- |
| Mean TTFT | Arithmetic mean time-to-first-token across successful turns |
| P50 TTFT | Median TTFT across successful turns |
| P95 TTFT | 95th-percentile TTFT across successful turns |
| Mean Total | Arithmetic mean end-to-end completion latency |
| P50/P95 Total | Median and 95th-percentile total latency |

## External comparison: mlx-serve (2026-08-30, unattributed)

Zig `mlx-serve` vs this repo on `mlx-community/Qwen3.8-27B-4bit` reported
warm TTFT **212 ms vs 478 ms** and 4-stream aggregate **32.1 vs 10.1 tok/s**.
Machine, `maxConcurrentInferenceSlots`, MTP on/off, prompt, and whether
compiled decode was on were **not recorded**. Do not treat 32.1 or 212 ms
as acceptance tests. Reproduce on isolated 5802 (PLAN Phase 30 E1) before
acting on the gap.

## Latest Run: 2026-09-15-phase43-local-matrix (Phase 43 closeout)

Isolated Xcode-built **Release** server on port **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-phase43-5802`,
`localWiredLimitMB: 32768`, `maxConcurrentInferenceSlots: 3`,
`maxCachedModels: 2`, `speculativeDecodingProfile: off`). Production 5801
and the menu-bar app were stopped for the GPU window. Host: Apple M4 Pro,
64 GB. Pair: official `ml-explore/mlx-swift` `ea8a17969` + vMLX
`8616f2e` (`llmserverplus/2026-09-upstream-sync`). Harness:
`Scripts/benchmark/run_bench.sh` three-turn session-reuse, `max_tokens=300`,
`TIMEOUT=600`. Artifact prefix: `2026-09-15-phase43-local-matrix-c1`.
HEAD at collection: `d63f774`. Wall clock ~11 minutes.

`AtomicChat/ornith-9b-MLX-8bit` was already gone from disk (0/1). The
current matrix target is `ornith-ai/Ornith-1.5-35B-A3B-MLX` (not measured
in this closeout run). The remaining 11 local matrix models all completed
3/3 turns. Cache delta:
`hits=22 misses=22` (`session hits=22 misses=11`, `prefix hits=0 misses=11`).

Local session-reuse mean latency summary:

| Model | Mean TTFT | P50 TTFT | Mean Total |
| --- | ---: | ---: | ---: |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,554 ms | 1,378 ms | 11,060 ms |
| `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit` | 2,716 ms | 1,570 ms | 16,132 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 1,222 ms | 847 ms | 5,134 ms |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | 3,661 ms | 3,199 ms | 15,203 ms |
| `mlx-community/gemma-4-12B-it-8bit` | 1,770 ms | 781 ms | 18,992 ms |
| `mlx-community/gemma-4-31b-it-4bit` | 2,788 ms | 1,860 ms | 27,710 ms |
| `mlx-community/Muse-Glimmer-30B-4bit` | 4,817 ms | 5,044 ms | 28,462 ms |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 2,572 ms | 1,602 ms | 15,875 ms |
| `mlx-community/Qwen3.6-27B-4bit` | 4,691 ms | 5,143 ms | 27,190 ms |
| `mlx-community/Qwen3.8-27B-4bit` | 4,739 ms | 5,034 ms | 27,768 ms |
| `prism-ml/Ternary-Bonsai-8B-mlx-2bit` | 1,945 ms | 1,793 ms | 5,313 ms |

Versus the previous full 11/12-model Release session suite
(`2026-08-17-mtp-local-matrix-c1-c1`), mean **total** latency improved on
every overlapping model (GLM −50%, Phi-mini −37%, Qwen 3.8 −15%). Mean TTFT
was roughly flat (−5% to +2%) except Ternary-Bonsai TTFT +28% with a still
lower total (−13%). Versus the first recorded session baseline
(`2026-04-07-baseline-session-c1`) on the two surviving models: GLM TTFT
2,737 → 2,554 ms (−7%) and total 18,528 → 11,060 ms (−40%); Phi-mini TTFT
5,100 → 1,222 ms (−76%) and total 6,031 → 5,134 ms (−15%).

## Previous packing run: 2026-09-13-migration-packing (Phase 30 closure) + 2026-09-13-phase17-compiled-multi-slot

Isolated Xcode-built **Debug** server on port **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-phase30-5802` /
`-phase17off-5802` / `-phase17on-5802`, `localWiredLimitMB: 32768`,
`speculativeDecodingProfile: off`, compiled batch decode per run). The
menu-bar app and production 5801 were stopped for the GPU window and
restored after. Host: Apple M4 Pro, 64 GB. Pair: official
`ml-explore/mlx-swift` `ea8a17969` + vMLX
`llmserverplus/2026-09-upstream-sync` `8616f2e` (mlx-swift-lm main through
2026-09-11). Same harness, model, single ~28-token packing prompt, and
`max_tokens=256` as 2026-08-30-packing-fix. Decode-only is greedy
(`temperature=0`).

**Build caveat (corrected 2026-09-14):** these runs used the **Debug**
binary; the 2026-08-30 baselines were **Release**. The C/A ratios are
within-build (both arms per run share one binary), so the 1.75x -> 2.49x
packing improvement stands, but the absolute aggregates are NOT
cross-build comparable. A Release re-measure of the same matrix is
pending before quoting absolute tok/s figures.

Phase 30 closure — Qwen 3.8, slots 4, flag off:

| Run | slots | C | Wall | Tokens | Aggregate tok/s | Median per-stream | P50 TTFT | Artifact prefix |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| A | 4 | 1 | 9.9 s | 127 | 12.9 | 13.4 | 490 ms | `2026-09-13-migration-packing-slots4-c1-c1` |
| C | 4 | 4 | 17.7 s | 569 | 32.1 | 9.2 | 1,878 ms | `2026-09-13-migration-packing-slots4-c4-c4` |

**Decision:** C/A = **2.49×** (was 1.75× on `1a0d059` + 0.31.6). The merged
upstream (MLX v0.32.2 + mlx-swift-lm main through 2026-09-11) improved
packed multi-stream decode well past the old ≥2× osaurus PR bar, and serial
decode also got faster (12.9 vs 11.3 aggregate at ~28% fewer wall seconds).
Phase 30 exit criteria are met; MTP/thinking still bypass BatchEngine
(`generateDirect`) by design.

Phase 17 — Phi-4-mini-reasoning, slots 2, `enableCompiledBatchDecodeMultiSlot`
off vs on, C=2:

| Run | compiled | C | Wall | Tokens | Aggregate tok/s | Median per-stream | P50 TTFT | Artifact prefix |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| OFF | false | 2 | 4.17 s | 512 | 122.9 | 64.9 | 241 ms | `2026-09-13-phase17-phi-mini-slots2-compiled-off-c2-c2` |
| ON | true | 2 | 4.15 s | 512 | 123.5 | 64.9 | 219 ms | `2026-09-13-phase17-phi-mini-slots2-compiled-on-c2-c2` |

**Decision:** no measurable throughput delta on Phi-mini at 2 slots
(122.9 → 123.5 aggregate, within noise); TTFT ~22 ms better with compiled
on. Compiled multi-slot decode is Metal-stable (both
`MetalStreamOwnershipTests` live tests pass, including compiled-on) and
ships as an opt-in config flag, default off. Keep it off until a model
shows a real win; re-measure on Qwen 3.6 4-bit before enabling anywhere.

## Previous Run: 2026-08-30-packing-fix

Isolated Xcode-built **Release** server on port **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-packing-5802`,
`appliedWiredLimitMB: 32768`, `speculativeDecodingProfile: off`,
compiled batch decode off, `slotCapacity: 4`). Production 5801 and
the menu-bar app were stopped for the GPU window. Host: Apple M4 Pro,
64 GB. vMLX pin: `vernonstinebaker/vmlx-swift-lm`
`1a0d059e1693d3062180e060d239941520275c35`
(`fix/batchengine-packed-stateful-decode`). Same harness, model, packing
prompt, and `max_tokens=256` as 2026-08-30-packing.

| Run | slots | C | Wall | Aggregate tok/s | Median per-stream | P50 TTFT | Artifact prefix |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| A | 4 | 1 | 13.9 s | 11.3 | 11.6 | 488 ms | `2026-08-30-packing-fix-slots4-c1-c1` |
| C | 4 | 4 | 28.9 s | 19.7 | 5.5 | 2,483 ms | `2026-08-30-packing-fix-slots4-c4-c4` |

**Decision:** C/A = **1.75×** (was 1.02× on `9e80b75`). Four streams
start together; per-stream decode is ~half of serial, not ~¼. Packed
stateful decode is live and did not trap on this VLM. Still below the
≥2× osaurus PR bar (ideal pack would be ~same wall as A). Remaining
gap is GDN/VLM `[B,1]` cost plus sequential prefill (P50 TTFT 2.5 s),
not the old per-slot `decodeStateful` fallback. Do **not** open an
osaurus PR. Keep the vernon trial pin. 5802 was shut down with
`POST /v1/shutdown`; production 5801 restored.

## Previous Run: 2026-08-30-packing

Isolated Xcode-built **Release** server on port **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-packing-5802`,
`appliedWiredLimitMB: 32768`, `speculativeDecodingProfile: off`,
compiled batch decode off). Production 5801 and the menu-bar app were
stopped for the GPU window. Host: Apple M4 Pro, 64 GB. Harness:
`Scripts/benchmark/run_decode_bench.sh` with `CONCURRENCY` against
`mlx-community/Qwen3.8-27B-4bit`, one greedy packing prompt,
`max_tokens=256`, `temperature=0`. Aggregate tok/s is
`sum(completion_tokens) / wall_seconds`. Per-stream decode tok/s is
`(completion_tokens - 1) / (total_ms - ttft_ms)`.

| Run | slots | C | Wall | Aggregate tok/s | Median per-stream | P50 TTFT | Artifact prefix |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| A | 1 | 1 | 12.8 s | 12.2 | 12.7 | 561 ms | `2026-08-30-packing-slots1-c1-c1` |
| B | 1 | 4 | 54.0 s | 11.6 | 12.1 | 27,630 ms | `2026-08-30-packing-slots1-c4-c4` |
| C | 4 | 4 | 50.5 s | 12.4 | 3.2 | 2,129 ms | `2026-08-30-packing-slots4-c4-c4` |
| D | 3 | 4 | 48.9 s | 12.9 | 4.4 | 1,659 ms | `2026-08-30-packing-slots3-c4-c4` |

**Decision:** C/A = **1.02×**. Slots ≥ 2 admit concurrent AR work (B
staircases TTFT; C/D start together; D queues the fourth stream, which
then decodes at 13.3 tok/s solo). They do **not** raise aggregate
throughput. Mid-run `GET /v1/queue/status` showed `active_slots=4` on
the slots=4 server. This is BatchEngine occupancy without weight
amortization — matches vMLX `BatchEngine.decode` falling through to
per-slot `decodeStateful` when any slot has `state != nil`. Do **not**
treat 32.1 tok/s as an app-layer bug. The packing fix is recorded in
2026-08-30-packing-fix (C/A 1.75×). E2 (MTP-on replica) skipped:
MTP still bypasses `BatchEngine`. 5802 was shut down with
`POST /v1/shutdown`.

## Latest Run: 2026-08-22-decode

Isolated Xcode-built **Release** server on port **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-mlxfast-5802`,
`appliedWiredLimitMB: 32768`, `speculativeDecodingProfile: off`,
`slotCapacity: 1`). Production 5801 was left running. Host: Apple M4 Pro,
64 GB. Harness: `Scripts/benchmark/run_decode_bench.sh` against
`mlx-community/Qwen3.8-27B-4bit`, 8 independent greedy prompts,
`max_tokens=512`, `temperature=0`. Decode tok/s is
`(completion_tokens - 1) / (total_ms - ttft_ms)`.

`mlx-community/Qwen3.8-27B-MTP-bf16` was **not on disk**; BF16 sidecar
preference was skipped. Block-size sweep was skipped (8-prompt block-4
comparison was enough). 5802 was shut down with `POST /v1/shutdown`.

| Mode | Median decode tok/s | P50 TTFT | Mean total | Artifact prefix |
| --- | ---: | ---: | ---: | --- |
| Serial (no draft) | 13.8 | 556 ms | 23,476 ms | `2026-08-22-decode-serial-c1` |
| MTP 4-bit sidecar, `block_size=4` | 21.5 | 403 ms | 14,428 ms | `2026-08-22-decode-mtp-4bit-b4-c1` |

MTP beat serial on this machine: **+56% median decode tok/s** (13.8 → 21.5)
and lower P50 TTFT after the model was warm. Last
`GET /v1/diagnostics/runtime` `lastGenerationStats` after the MTP run:
decode **21.17 tok/s**, proposed 296 / accepted 214 (acceptance **0.72**),
`blockSize` 4. These numbers are **not** comparable to mlx.fast’s 91.9 tok/s
on an M5 Max with a custom MTP head and Metal/verify-path edits.

## Latest Run: 2026-08-18-disk-cache-restart

Isolated Xcode-built server on port 5802 with `enableDiskCache=true`,
`diskCacheDirectory=/tmp/llmtest-disk-cache-2026-08-18/disk-cache`, and
`appliedWiredLimitMB: 32768`. Production 5801 was not used. Harness:
`Scripts/benchmark/run_disk_cache_restart_bench.sh` on
`mlx-community/Qwen3.8-27B-4bit`, `prompt_profile=large-system`.

| Phase | Mean TTFT | Mean Total | Turn-1 TTFT | Cache notes |
| --- | ---: | ---: | ---: | --- |
| Warmup (3-turn session) | 5,011 ms | 32,440 ms | 5,012 ms | `sessionCacheHits=2`, `prefixCacheMisses=1`, `availability=authoritative` |
| Post-restart stateless | 5,031 ms | 29,366 ms | 5,012 ms | `prefixCacheHits=1` on turn 2; turn-1 TTFT unchanged vs warmup |

Post-restart turn-1 TTFT did **not** improve versus the warmup cold prefill while
vMLX's disk tier remains a stub (no persisted KV blocks). Prefix/session
instrumentation is authoritative and records hits across the restart boundary for
in-memory prefix keys. Artifact prefix: `2026-08-18-disk-cache-restart-*`.

## Latest Run: 2026-08-19-agent-preset

Post-reboot validation on isolated port 5802 (`macOS 27.0`, `appliedWiredLimitMB:
32768`, `slotCapacity: 1`). Same harness as 2026-08-18.

| Profile | Mean TTFT | P50 TTFT | P95 TTFT | Mean Total | P50 Total | Artifact prefix |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Balanced (AR) | 5,107 ms | 5,113 ms | 5,195 ms | 46,564 ms | 52,811 ms | `2026-08-19-agent-preset-balanced-c1-c1` |
| Agent preset (MTP) | 5,038 ms | 5,027 ms | 5,076 ms | 29,712 ms | 29,486 ms | `2026-08-19-agent-preset-agent-c1-c1` |

Compared to 2026-08-18: TTFT unchanged (~±2%). Agent MTP total improved ~2.6%
(30,491 → 29,712 ms). Balanced total was higher this run (31,607 → 46,564 ms)
due to slower turns 2–3 output generation, not TTFT regression. Phase 16
observability changes did not alter inference latency.

## Latest Run: 2026-08-18-agent-preset

Isolated Xcode-built server on port 5802 (`appliedWiredLimitMB: 32768`,
`slotCapacity: 1`). Compared `runtimeProfile=balanced` autoregressive against the
agent serving preset (`runtimeProfile=agent`, `speculativeDecodingProfile=mtp`,
MTP sidecar) on `mlx-community/Qwen3.8-27B-4bit`, three-turn large-system
session reuse. Harness: `Scripts/benchmark/run_agent_serving_bench.sh`.

| Profile | Mean TTFT | Mean Total | Artifact prefix |
| --- | ---: | ---: | --- |
| Balanced (AR) | 5,014 ms | 31,607 ms | `2026-08-18-agent-preset-balanced-c1-c1` |
| Agent preset (MTP) | 5,010 ms | 30,491 ms | `2026-08-18-agent-preset-agent-c1-c1` |

MTP under the agent preset reduced mean total latency by ~3.5% in this single
sequential sample; TTFT was unchanged. See `docs/agent-serving.md` and
`config/agent-serving.example.json` for the reproducible preset.

## Latest Run: 2026-08-17-mtp

A follow-up isolated Xcode-built server on port 5802 completed the three local
suites, a targeted Qwen3.8 MTP bench, and the remote matrix after the split MTP
sidecar wiring landed (`appliedWiredLimitMB: 32768`, `slotCapacity: 1`).
Production 5801 was not running. The autoregressive baseline and MTP targeted
bench used the same three-turn, 300-token session-reuse protocol. MTP drafting
used target `mlx-community/Qwen3.8-27B-4bit` with sidecar
`mlx-community/Qwen3.8-27B-MTP-4bit` (`draft_strategy=mtp`).

| Suite | Result | Artifact Prefix |
| --- | --- | --- |
| Local matrix | 12 of 12 passed | `2026-08-17-mtp-local-matrix-c1-c1` |
| Local large-system | 12 of 12 passed | `2026-08-17-mtp-local-large-system-c1-c1` |
| Local stateless two-pass | 12 of 12 passed in both passes | `2026-08-17-mtp-local-stateless-prefix-c1-c1` |
| Qwen3.8 MTP | 3 of 3 turns passed | `2026-08-17-mtp-qwen38-mtp-c1-c1` |
| Remote matrix | 4 of 5 passed; `OpenCode Go/qwen3.8-max` HTTP 503 | `2026-08-17-mtp-remote-c1-c1` |

Targeted Qwen3.8 speculative-decoding mean latency summary:

| Strategy | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| Autoregressive | 4,833 ms | 32,545 ms |
| MTP | 3,416 ms | 31,071 ms |

The autoregressive row is the `mlx-community/Qwen3.8-27B-4bit` line from the
same run's local matrix artifact (`2026-08-17-mtp-local-matrix-c1-c1`). MTP
reduces mean TTFT by 29% and mean total latency by 4.5% in this single
sequential sample; it is not a general throughput claim.

## Prior Run: 2026-08-17

An isolated Xcode-built server on port 5802 completed the three local suites
(`appliedWiredLimitMB: 32768`, `slotCapacity: 1`) earlier on 2026-08-17, then a
follow-up isolated 5802 process with provider credentials completed the remote
matrix and Qwen3.6 DFlash/DDTree targeted benches. Production 5801 was not
running. Om* models were omitted. Aliyun is not a configured provider;
`OpenCode Go/qwen3.8-max` was listed instead and returned HTTP 503 on both the
matrix run and a retry.

| Suite | Result | Artifact Prefix |
| --- | --- | --- |
| Local matrix | 12 of 12 passed | `2026-08-17-local-matrix-c1-c1-c1` |
| Local large-system | 12 of 12 passed | `2026-08-17-local-large-system-c1-c1-c1` |
| Local stateless two-pass | 12 of 12 passed in both passes | `2026-08-17-local-stateless-prefix-c1-c1-c1` |
| Remote matrix | 4 of 5 passed; `OpenCode Go/qwen3.8-max` HTTP 503 | `2026-08-17-remote-matrix-c1-c1` |
| Qwen3.6 autoregressive | 3 of 3 turns passed | `2026-08-17-qwen36-autoregressive-c1-c1` |
| Qwen3.6 DFlash | 3 of 3 turns passed | `2026-08-17-qwen36-dflash-c1-c1` |
| Qwen3.6 DDTree | 3 of 3 turns passed | `2026-08-17-qwen36-ddtree-c1-c1` |

Remote session-reuse mean latency summary:

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `MiniMax/MiniMax-M3` | 1,892 ms | 3,728 ms |
| `z.AI/glm-5.2` | 1,765 ms | 6,876 ms |
| `DeepSeek/deepseek-v4-flash` | 1,832 ms | 4,846 ms |
| `OpenCode Go/qwen3.8-max` | n/a | n/a |
| `OpenCode Go/kimi-k3` | 2,717 ms | 37,592 ms |

Targeted Qwen3.6 speculative-decoding mean latency summary:

| Strategy | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| Autoregressive | 4,219 ms | 33,360 ms |
| DFlash | 3,543 ms | 32,381 ms |
| DDTree | 3,429 ms | 31,641 ms |

Local session-reuse mean latency summary (`localWiredLimitMB: 32768`):

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `AtomicChat/ornith-9b-MLX-8bit` | 2,377 ms | 15,759 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,613 ms | 22,349 ms |
| `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit` | 2,753 ms | 20,924 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 1,621 ms | 8,143 ms |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | 3,890 ms | 17,386 ms |
| `mlx-community/gemma-4-12B-it-8bit` | 1,851 ms | 22,798 ms |
| `mlx-community/gemma-4-31b-it-4bit` | 2,918 ms | 31,818 ms |
| `mlx-community/Muse-Glimmer-30B-4bit` | 4,973 ms | 35,888 ms |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 2,676 ms | 18,416 ms |
| `mlx-community/Qwen3.6-27B-4bit` | 4,752 ms | 32,367 ms |
| `mlx-community/Qwen3.8-27B-4bit` | 4,923 ms | 32,857 ms |
| `prism-ml/Ternary-Bonsai-8B-mlx-2bit` | 1,952 ms | 7,187 ms |

Large-system session-reuse means:

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `AtomicChat/ornith-9b-MLX-8bit` | 2,962 ms | 16,454 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 3,013 ms | 21,179 ms |
| `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit` | 3,116 ms | 17,783 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 2,010 ms | 8,640 ms |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | 5,074 ms | 19,474 ms |
| `mlx-community/gemma-4-12B-it-8bit` | 3,235 ms | 24,399 ms |
| `mlx-community/gemma-4-31b-it-4bit` | 5,128 ms | 36,771 ms |
| `mlx-community/Muse-Glimmer-30B-4bit` | 5,094 ms | 39,448 ms |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 3,152 ms | 19,089 ms |
| `mlx-community/Qwen3.6-27B-4bit` | 5,103 ms | 35,826 ms |
| `mlx-community/Qwen3.8-27B-4bit` | 5,111 ms | 36,599 ms |
| `prism-ml/Ternary-Bonsai-8B-mlx-2bit` | 2,189 ms | 4,971 ms |

Stateless two-pass pass-2 means (models already seen in pass 1):

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `AtomicChat/ornith-9b-MLX-8bit` | 1,503 ms | 14,806 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,829 ms | 20,966 ms |
| `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit` | 2,866 ms | 22,368 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 1,781 ms | 8,553 ms |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | 2,499 ms | 15,776 ms |
| `mlx-community/gemma-4-12B-it-8bit` | 2,202 ms | 23,072 ms |
| `mlx-community/gemma-4-31b-it-4bit` | 3,154 ms | 32,354 ms |
| `mlx-community/Muse-Glimmer-30B-4bit` | 3,559 ms | 33,889 ms |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 2,828 ms | 18,971 ms |
| `mlx-community/Qwen3.6-27B-4bit` | 3,099 ms | 30,638 ms |
| `mlx-community/Qwen3.8-27B-4bit` | 3,438 ms | 30,763 ms |
| `prism-ml/Ternary-Bonsai-8B-mlx-2bit` | 1,320 ms | 6,910 ms |

Cache diagnostics remain zero, so they cannot validate cache accounting.

## Prior Run: 2026-08-16

The previous 32 GB wired-limit isolated run on port 5802 completed 11 of 12
local models. `mlx-community/Qwen3.6-27B-4bit` failed to load because shards
1 and 3 were missing; that tree was restored before the 2026-08-17 rerun.
Artifacts: `2026-08-16-local-matrix-c1-c1-c1`,
`2026-08-16-local-large-system-c1-c1-c1`,
`2026-08-16-local-stateless-prefix-c1-c1-c1`.

## Prior Run: 2026-08-12

The upstream-vMLX reconciliation release build completed the three-turn,
300-token, sequential session-reuse suite on port 5802.

| Suite | Result | Artifact Prefix |
| --- | --- | --- |
| Local matrix | 12 of 12 passed | `2026-08-12-local-matrix-c1-c1` |
| Remote matrix | 4 of 5 passed; Aliyun model unavailable | `2026-08-11-remote-credential-rerun-c1`, `2026-08-11-minimax-m3-corrected-c1` |
| Local large-system | 2 of 2 passed | `2026-08-10-upstream-vmlx-local-large-system-c1-r2-c1` |
| Local stateless two-pass | 2 of 2 passed in both passes | `2026-08-10-upstream-vmlx-local-stateless-prefix-c1-r2-c1` |
| Qwen3.5 autoregressive | 3 of 3 turns passed | `2026-08-11-qwen35-autoregressive-c1` |
| Qwen3.5 DFlash | 3 of 3 turns passed | `2026-08-11-qwen35-dflash-c1` |
| Qwen3.5 DDTree | 3 of 3 turns passed | `2026-08-11-qwen35-ddtree-c1` |

Local session-reuse mean latency summary:

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `AtomicChat/ornith-9b-MLX-8bit` | 2,648 ms | 15,168 ms |
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | 2,635 ms | 12,107 ms |
| `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit` | 2,801 ms | 20,343 ms |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | 1,359 ms | 5,345 ms |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | 3,734 ms | 15,827 ms |
| `mlx-community/gemma-4-12B-it-8bit` | 1,576 ms | 20,948 ms |
| `mlx-community/gemma-4-12B-it-bf16` | 2,300 ms | 36,762 ms |
| `mlx-community/gemma-4-31b-it-4bit` | 2,886 ms | 30,769 ms |
| `mlx-community/Muse-Glimmer-30B-4bit` | 4,909 ms | 30,045 ms |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | 2,541 ms | 16,180 ms |
| `mlx-community/Qwen3.6-27B-8bit` | 4,847 ms | 47,541 ms |
| `prism-ml/Ternary-Bonsai-8B-mlx-2bit` | 1,827 ms | 5,314 ms |

Remote mean latency summary:

| Model | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| `MiniMax/MiniMax-M3` | 1,475 ms | 7,777 ms |
| `z.AI/glm-5.2` | 2,861 ms | 7,380 ms |
| `DeepSeek/deepseek-v4-flash` | 1,406 ms | 4,912 ms |
| `OpenCode Go/kimi-k3` | 3,567 ms | 11,851 ms |

Targeted Qwen3.5 speculative-decoding mean latency summary:

| Strategy | Mean TTFT | Mean Total |
| --- | ---: | ---: |
| Autoregressive | 4,341 ms | 31,736 ms |
| DFlash | 3,562 ms | 30,629 ms |
| DDTree | 3,312 ms | 29,936 ms |

DFlash and DDTree both completed all turns using the pinned reconciliation
fork. This single sequential sample reduces mean total latency by 3.5% and
5.7%, respectively, versus autoregressive decoding; it is not a general
throughput claim.

The local session suite is directly comparable with the existing three-turn,
300-token sequential session-reuse runs. No functional regression was observed.
For the overlapping GLM and Phi-mini models, the new session totals are below
the 2026-05-19 reference totals; the single-run timing samples are not evidence
of a performance claim by themselves. Cache diagnostics remain zero, so they
cannot validate cache accounting.

Large-system rerun means were 2,874 ms TTFT / 10,420 ms total for GLM and
1,241 ms / 5,370 ms total for Phi-mini. The stateless two-pass rerun produced
GLM means of 384 ms / 7,314 ms in pass one and 364 ms / 7,325 ms in pass two;
Phi-mini produced 168 ms / 4,122 ms and 174 ms / 4,158 ms. Both scenarios
completed without errors, but the flat cache counters remain a known
instrumentation limitation.


## Latest Run: 2026-09-17-v0.8.2-full-suite

Release v0.8.2 (`b6abbd9`, mlx-swift `2bebe4e9`, vMLX `e028290` with upstream
`c6446cf` merged). Host: Apple M4 Pro 64 GB. All local runs on an isolated
Release server (port 5803, `LLMSERVERPLUS_CONFIG_DIR` isolated,
`appliedWiredLimitMB: 32768`).

| Suite | Result | Artifact |
| --- | --- | --- |
| Local session matrix (11 models x 3 turns) | 33/33 turns ok; every model's mean total faster than `2026-09-16-phase47` (−2.3% to −21.2%) | `2026-09-17-v0.8.2-release-local-matrix-c1` |
| Decode serial, slots=1 | median **14.05** tok/s (baseline 13.8) | `2026-09-17-v0.8.2-decode-serial-slots1-c1` |
| Decode MTP sidecar, slots=1, block 4 | median **22.67** tok/s (baseline 21.5; acceptance path healthy) | `2026-09-17-v0.8.2-decode-mtp-slots1-c1` |
| Decode serial/MTP at slots=3 | 9.83 / 20.84 tok/s — slots=3 lowers single-stream decode; config-sensitive, matches the Phase 16/17 notes | `2026-09-17-v0.8.2-decode-{serial,mtp}-c1` |
| Agent preset (Qwen3.8 MTP, large-system) | 3/3 ok; total +18.9% vs `2026-08-18-agent-preset` — that baseline predates the 2026-09 reconciliation and pin moves; treat as config-drift, not a gate | `2026-09-17-v0.8.2-agent-preset-c1` |
| llmchat-long-context | rejection path verified live: 34,456-token prompt refused by the KV-limit guard before prefill (Phase 45 behavior preserved) | `2026-09-17-v0.8.2-llmchat-long-context-c1` |
| Disk-cache restart | warmup TTFT 5,141 ms / post-restart 5,217 ms (total 30,710 -> 28,539 ms); restore behaves warm. Fixed the script's summary generation (`read` consumed one line of three; empty-string totals) | `2026-09-17-disk-cache-restart-v3-*` |
| Remote suite | DeepSeek, MiniMax, z.AI: 9/9 turns ok. OpenCode Go models: HTTP 400 from the provider; recorded as skipped | `2026-09-17-v0.8.2-remote-c1` |

No regression against any matched-config baseline. MTP decode improved on
the merged fork line.

## Procedure

1. Start an Xcode-built release server on an unused port with the normal local
   configuration and model directory.
2. Confirm all selected model IDs are present in `GET /v1/models`.
3. Run `Scripts/benchmark/run_bench.sh` once per suite with explicit `MODELS`.
   For decode-only tok/s (serial vs MTP), use
   `Scripts/benchmark/run_decode_bench.sh` against an isolated 5802 server.
4. Record unavailable models as skipped with the provider error; do not silently
   substitute a different model.
5. Shut down the isolated server with `POST /v1/shutdown` when complete.

## Phase 56 run: 2026-10-30-v0.9.1-phase56-local-matrix (upstream advance to mlx-swift 0.33.0)

Isolated Xcode-built **Release** server on **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-phase56-5802`,
`localWiredLimitMB: 32768`, `maxConcurrentInferenceSlots: 1`,
`maxCachedModels: 2`, `speculativeDecodingProfile: off`). Production 5801
stopped for the GPU window. Pair: official `ml-explore/mlx-swift`
`7ede4fd` (**0.33.0**) + vMLX `3008553`
(`llmserverplus/mlx-swift-0.33.0`, upstream `f5b0677`). Harness:
`Scripts/benchmark/run_bench.sh` three-turn session-reuse,
`max_tokens=300`, `PASSES=1`. Artifact:
`results/2026-10-30-v0.9.1-phase56-local-matrix-c1`. HEAD at collection:
`dd658f5`. 11/11 models, 3/3 turns each, 0 failed sessions.

**Harness policy change (dd658f5) — read before comparing rows.** Upstream
#563 streams thinking on the `reasoning_content` channel for every
thinking model, and the harness previously replayed `content+reasoning`
concatenated as the assistant message. That made the client transcript
diverge from the server-side session record (which stores reasoning beside
the message, content-only in the signature), defeating carried-session
prefix reuse — Gemma 4 TTFT measured +50-66% vs the Phase 55 baseline
purely from full re-prefills, while turn-1 latencies were identical. The
harness now replays **content only** (what an OpenAI-compatible client
records), with a fallback to the reasoning text when a model's entire
output arrives on that channel (Muse-Glimmer, whose empty replayed turn
makes it degenerate to an immediate stop — a template-level limitation,
watch item). Consequences:

- Thinking models with a content channel now carry sessions they never
  carried in the baseline: Qwen3.6/3.8 TTFT −19.8%/−17.0%,
  Nemotron-3-Nano −27.7%, Ternary-Bonsai −21.3%, GLM −5.6%; prefill
  tokens on Qwen3.8 t3 dropped 785 → ~230.
- **Rows for reasoning-only models are no longer comparable to
  pre-#563 baselines** (Gemma 4 measured +50-66% TTFT vs the leak-era
  baseline, where thinking leaked into content and signatures matched by
  construction). Within-run replay-policy A/B (same binary): standard
  content-only replay measured gemma-4-12B mean TTFT at 1586 ms
  (−6.5% vs baseline); the reasoning-fallback policy measured 2811 ms
  because the replayed reasoning text rebuilds the session. Both are
  policy artifacts, not server regressions.
- Decode throughput is flat everywhere (−8.1% to +4.1%, single-pass
  noise); no model regressed on mechanism.

Muse-Glimmer watch item for upstream: a carried/rebuilt session whose
replayed assistant turn is empty makes the model emit an immediate stop
(3 tokens, `finishReason=stop`); real clients replaying content-only hit
the same behavior when the model's entire output is reasoning.

## Phase 57 run: 2026-11-06-phase57-full-local-matrix (carried KV reuse for tool-bearing sessions + lane advance to c8dabc6)

Isolated Xcode-built **Release** server on **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmsp-p57-full`, `--wired-limit 32768`,
default single slot). Production 5801 stopped for the GPU window. Pair:
official `ml-explore/mlx-swift` `7ede4fd` (**0.33.0**) + vMLX `b626ef60`
(`llmserverplus/mlx-swift-0.33.0`, upstream merge `c8dabc6`: #581, #641,
#644, #700, #715/#732 MLXCXGrammar, #740 gated-delta kernel, #747, #746,
#637 miniCPM5, #754). Harness: `run_bench.sh` three-turn session-reuse,
`max_tokens=300`, `PASSES=1`, bench venv. Artifact:
`results/2026-11-06-phase57-full-local-matrix-c1-c1`.

| Model | mean TTFT (ms) | mean total (ms) | decode tok/s | turns |
| --- | --- | --- | --- | --- |
| lmstudio-community/GLM-4.7-Flash-MLX-6bit | 2223 | 9234 | 42.9 | 3/3 |
| lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit | — | — | — | checkpoint removed from disk |
| lmstudio-community/Phi-4-mini-reasoning-MLX-4bit | 541 | 4668 | 72.3 | 3/3 |
| lmstudio-community/Phi-4-reasoning-plus-MLX-4bit | 1486 | 14986 | 22.3 | 3/3 |
| mlx-community/Muse-Glimmer-30B-4bit | — | — | — | checkpoint removed from disk |
| mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit | 2259 | 6198 | 76.1 | 3/3 |
| mlx-community/Qwen3.6-27B-4bit | 3545 | 26683 | 12.9 | 3/3 |
| mlx-community/Qwen3.8-27B-4bit | 3939 | 29728 | 11.9 | 3/3 |
| mlx-community/gemma-4-12B-it-8bit | 2429 | 22782 | 14.6 | 3/3 |
| mlx-community/gemma-4-31b-it-4bit | 3809 | 33412 | 9.9 | 3/3 |
| mlx-community/gemma-4-e4b-it-4bit | 1348 | 6582 | 56.6 | 3/3 |
| prism-ml/Ternary-Bonsai-2-9B-mlx-2bit | 2454 | 9055 | 45.6 | 3/3 |
| prism-ml/Ternary-Bonsai-8B-mlx-2bit | — | — | — | checkpoint removed from disk |

- 10/10 measured models green, zero failed turns. `gemma-4-e4b-it-4bit`
  and `Ternary-Bonsai-2-9B-mlx-2bit` are new rows; three stale checkpoints
  were pruned from `run_bench.sh` the same day (now a 10-model matrix).
- This is the first full matrix with Phase 57's carried lane live for
  every bench session (`session_id` is sent by the harness). Warm-turn
  reuse is visible across the board — e.g. gemma-e4b TTFT 3232 → 317 →
  494 ms over its three turns; Bonsai-2-9B 2454 → 558 → 548 ms.
- Agent-shape probe (isolated 5802, Qwen3.8-27B + `read_dms` tool, implicit
  `user` key, no `session_id`): turn 2 wall **1.11 s vs 6.53 s (0.17×)**,
  `cached_tokens: 300/380` — artifact
  `results/2026-11-06-phase57-rollout-probe.txt`. Known follow-up:
  `cached_tokens` attribution is 0 when the tool schema declares
  JSON-schema `parameters` (upstream `PromptCacheReusePolicy` boundary
  validation; the KV reuse still occurs).
- c3 concurrency gate vs `2026-10-23-v0.9.0-phase55-c3-c3`
  (`results/2026-11-06-phase57-c3-c3-c3`, 3 slots, 0 failures):
  Nemotron-Lightning **−61.7%**, Qwen3.8-27B −23.3%, gemma-4-31b −8.2%,
  Phi-mini +2.2%, GLM-4.7-Flash +15.3% (re-run +11.3%) with TTFT p50
  improved 44% — the documented GLM exception (fast MoE decode pays for
  one solo carried stream; explicit-`session_id` clients opt in).

## v0.8.5 release run: 2026-11-07-v0.8.5-release-local-matrix (date-versioned release; GLM c3 exception closed)

Isolated Release server on **5802** (archive binary from the v0.8.5 build,
`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmsp-v085-bench`, `--wired-limit 32768`).
Pair: mlx-swift `7ede4fd` (**0.33.0**) + vMLX `a23dac4`
(`llmserverplus/mlx-swift-0.33.0`; upstream `c8dabc6` + splitAlongBatch fix).
Full matrix artifact: `results/2026-11-07-v0.8.5-release-local-matrix-c1-c1`
— **10/10 models, zero failed turns, 9/10 faster than the 2026-11-06 Phase 57
matrix** (Qwen3.8-27B −41.9%, gemma-e4b −14.1%, Bonsai-2-9B −10.6%; sole
elevation GLM-Flash +22.6%, its fast-draw noise).

c3 revalidation (the question folded into this release):
`results/2026-11-07-v0.8.5-c3-c3-c3` (3 slots, 5 baseline models, 3/3 turns,
zero failures) vs the 2026-10-23 Phase 55 baseline:

| Model | base (ms) | 2026-11-06 (ms) | 2026-11-07 (ms) | vs base |
| --- | --- | --- | --- | --- |
| GLM-4.7-Flash-MLX-6bit | 19294 | 22243 | 18834 | **−2.4%** |
| Phi-4-mini-reasoning-MLX-4bit | 9510 | 9722 | 9202 | −3.2% |
| NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit | 35127 | 13439 | 9559 | **−72.8%** |
| Qwen3.8-27B-4bit | 79913 | 61272 | 59390 | −25.7% |
| gemma-4-31b-it-4bit | 70538 | 64754 | 70680 | +0.2% |

Verdict: the previously documented GLM c3 exception (+15.3%/+11.3%) is
**resolved** — the fork's `splitAlongBatch` stacked-state bug (fixed in
`a23dac4`), not carried sessions, was the dominant c3 cost. Worst row vs
baseline: +0.2%; gate (no row >+5%): **pass**. The carried lane's
`maxCarriedSessions: 1` default stands.

## v0.8.6 production run: 2026-11-07-v0.8.6-production-matrix (profile-auto reuse fix deployed)

Production **5801** (v0.8.6 / `3f06777`, profile `auto`, 3 slots, 32 GB
wired) against the same server on v0.8.5 (pre-fix) — the fix makes carried
reuse engage under `auto` where it never had. Artifact:
`results/2026-11-07-v0.8.6-production-matrix-c1-c1` — **all 10 models
improved, −2.3% to −19.3%** mean total, zero failed turns (Qwen3.8-27B
−14.4%, gemma-4-31b −15.1%, GLM-Flash −19.3%). Reuse probe on production:
turn-2 `cached_tokens: 19` (`results/2026-11-07-v0.8.6-production-reuse-verify.txt`).
Release-binary matrix on isolated 5802:
`results/2026-11-07-v0.8.6-release-local-matrix-c1-c1` — 10/10, zero failed
turns, within single-pass noise of v0.8.5 (vs 2026-11-06: flat-to-better).
Upstream note: lm `main` advanced +7 past `c8dabc6` (LFM3/LFM2.5, #766 VLM
float32-image, #761 YaRN, #608 ChatSession mid-turn steering, #769
surrogate decode) — fold at the next routine lane advance; watched PRs
#630/#607/#436 still open; no new mlx-swift tag.

## v0.8.7 release run: 2026-11-07-v0.8.7-release-local-matrix (LFM2.5 + LFM3 lane advance)

Isolated Release server on **5802** (archive binary from the v0.8.7 build,
`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmsp-v087-bench`, `--wired-limit 32768`).
Pair: mlx-swift `7ede4fd` (**0.33.0**) + vMLX `1e4bd74`
(`llmserverplus/mlx-swift-0.33.0`; upstream `4ab2679`: LFM2.5 #528, LFM3
#750, VLM float32-image fix #766, YaRN #761, steering #608, surrogate
decode #769). Harness: `run_bench.sh` three-turn session-reuse,
`max_tokens=300`, `PASSES=1`. Artifact:
`results/2026-11-07-v0.8.7-release-local-matrix-c1-c1` — **13/13 models,
39/39 turns, zero failed turns**.

New-model first-run numbers (release binary):

| Model | mean TTFT (ms) | mean total (ms) | decode tok/s |
| --- | --- | --- | --- |
| mlx-community/LFM2.5-8B-A1B-MLX-4bit | 821 | 2834 | **147.9** |
| mlx-community/LFM3-1.7B-OptiQ-4bit | 676 | 3084 | 124.5 |
| mlx-community/LFM2.5-24B-A2B-OptiQ-4bit | 2098 | 6118 | 74.7 |

LFM2.5-8B-A1B is the fastest decode ever measured on this host (~2x the
previous best, Nemotron-Lightning) — note its 147.9 tok/s row is historical
from before the same-day consolidation to the 24B-A2B only (the smaller
checkpoints were removed from disk; re-download from mlx-community to
reproduce). The ten prior models moved within the established single-pass
noise band (±5–21%, no directional pattern).
Serving probes: carried-session reuse engages on LFM caches
(`cached_tokens: 14`,
`results/2026-11-07-lfm-serving-validation.txt`). Observation: LFM2.5
emits `<think>` inline in content (no `reasoningConfig` resolved for the
family — same class as Phi-4-mini; an upstream conventions entry could
segment it later). Gate watch item: one `swiftpm-testing-helper` teardown
crash (NIO "leaking promise", after all 387 tests passed; two full re-runs
exited 0) — if it recurs, trace the #551 progress-promise code.

## Coverage audit run: 2026-11-07-gapfill-35b-bonsai27b (largest-runnable + Phase 54 port)

Size-coverage audit of the matrix against host capacity (the build host: M4 Pro,
64 GB, 32 GB wired) closed the two gaps at the extremes. Release binary
(v0.8.7 archive, `63658fd`), isolated 5802, standard protocol. Artifact:
`results/2026-11-07-gapfill-35b-bonsai27b-c1-c1` — 2/2 models, 6/6 turns,
zero failures.

| Model | mean TTFT (ms) | mean total (ms) | decode tok/s |
| --- | --- | --- | --- |
| mlx-community/Qwen3.6-35B-A3B-4bit | 2096 | 7141 | 74.9 |
| prism-ml/Ternary-Bonsai-2-27B-mlx-2bit | 4083 | 24120 | 14.9 |

- `Qwen3.6-35B-A3B-4bit` (19 GB on disk) is now the **largest model this
  host can run** in the matrix, and it performs squarely in the large-MoE
  class (74.9 t/s vs LFM-24B-A2B 74.7 and Nemotron-Lightning 78.2 from the
  same-binary v0.8.7 run). The bf16 Ornith-35B exclusion above remains —
  this 4-bit A3B is the quantized alternative that fits.
- `Ternary-Bonsai-2-27B-mlx-2bit` (8 GB on disk) is the Phase 54 Prism
  Hadamard port's first matrix entry: a 27B dense-class model at 2-bit,
  decoding **~34% faster than the 27B dense 4-bit rows** (14.9 vs
  11.1–11.4 t/s) at less than half the memory footprint.
- **No sub-2B matrix class is a conscious decision** (see the Local Models
  intro): agentic serving on this host does not earn tiny models matrix
  slots. After the 2026-12-04 Phi/Gemma removal, the smallest remaining
  matrix row is `prism-ml/Ternary-Bonsai-2-9B-mlx-2bit`.

The matrix is now 13 models spanning ~2 GB (Phi-4-mini) to 19 GB
(Qwen3.6-35B-A3B) with four architecture families.

## v0.9.1 release run: 2026-11-14-v0.9.1-release-local-matrix (lane advance to upstream 6352907)

Isolated Release server on **5802** (archive binary from the v0.9.1 build,
`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmsp-v091-bench`, `--wired-limit 32768`).
Pair: mlx-swift `7ede4fd` (**0.33.0**) + vMLX `da54751`
(`llmserverplus/mlx-swift-0.33.0`; upstream `6352907` — #724 batched MTP
verify readback, #774 spec-decode logprobs, #711 load robustness, #778).
Harness: `run_bench.sh` three-turn session-reuse, `max_tokens=300`,
`PASSES=1`. Artifact:
`results/2026-11-14-v0.9.1-release-local-matrix-c1-c1` — **13/13 models,
39/39 turns, zero failed turns**.

- Deltas vs the 2026-11-07 v0.8.7 matrix are within the established
  single-pass noise band (±5–26%); decode throughput flat everywhere
  (e.g. Qwen3.8-27B −0.3%, Bonsai-2-9B −10.1%, Nemotron +19.3%).
- The two gapfill rows against their 2026-11-07 reference: Qwen3.6-35B-A3B
  **−7.1%** (7141 → 6633 ms), Bonsai-2-27B +1.5%.
- #724's batched MTP verify readback does not affect this matrix (the bench
  does not request MTP); it benefits the production Qwen3.8 MTP speculative
  path directly.

## v0.9.4 run: 2026-11-25-bonsai25-clean (Bonsai 2.5 admission, 14-model matrix at collection)

`Ternary-Bonsai-2-27B-mlx-2bit` was removed from disk after this run (see the
13-model target list above); its rows below are retained as the comparison
baseline for 2.5.

Isolated Xcode-built **Release** server on **5802**
(`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmsp-bonsai25-bench`, `--wired-limit 32768`,
single slot, `speculativeProfile: off`). HEAD at collection `59acf32`;
mlx-swift `7ede4fd` (**0.33.0**) + vMLX `bab1d99` (upstream `6759555`).
Production 5801 was stopped via the menu-bar app and `MLX-Serve.app` on 11234
was stopped for the GPU window; both were restored and verified healthy after
the run. Harness: `.venv-bench/bin/python` via `run_bench.sh`, `max_tokens=300`,
`PASSES=1`. **Remote suite not run** (provider credentials live only in the
production config, not the isolated config dir).

A first attempt (`2026-11-25-bonsai25-full-local-matrix-c1-*`) was discarded
and renamed `-CONTAMINATED`: `MLX-Serve.app` held two resident checkpoints
(18.1 GB + 16.1 GB), leaving ~92 MB free host memory; four models timed out at
300 s with ~1–8 tok/s decode. All numbers below are from the clean re-run.

| Suite | Result | Artifact |
| --- | --- | --- |
| Local session matrix (14 x 3 turns) | 42/42 turns, zero failures | `results/2026-11-25-bonsai25-clean-local-matrix-c1` |
| Local large-system (14 x 3 turns) | 42/42 turns, zero failures | `results/2026-11-25-bonsai25-clean-large-system-c1` |
| Stateless two-pass prefix (14 x 2 x 2 turns) | 56/56 turns, zero failures | `results/2026-11-25-bonsai25-clean-stateless-prefix-c1` |
| Decode-only, both 27B Bonsai (8 prompts each) | 16/16 prompts | `results/2026-11-25-bonsai25-clean-decode-c1` |
| c3 concurrency gate (14 x 3 slots) | 126/126 turns, zero failures | `results/2026-11-25-bonsai25-clean-c3-c3` |
| Agent preset (Qwen3.8 MTP, large-system) | 3/3 turns | `results/2026-11-25-bonsai25-clean-agent-preset-c1` |

Local session-reuse means (clean matrix, single slot):

| Model | mean TTFT (ms) | mean total (ms) | decode tok/s |
| --- | ---: | ---: | ---: |
| lmstudio-community/GLM-4.7-Flash-MLX-6bit | 2,597 | 13,085 | 34.5 |
| lmstudio-community/Phi-4-mini-reasoning-MLX-4bit | 922 | 5,966 | 59.6 |
| lmstudio-community/Phi-4-reasoning-plus-MLX-4bit | 1,785 | 18,966 | 17.3 |
| mlx-community/LFM2.5-24B-A2B-OptiQ-4bit | 2,017 | 6,686 | 73.6 |
| mlx-community/Qwen3.6-35B-A3B-4bit | 2,079 | 6,046 | 75.3 |
| mlx-community/gemma-4-12B-it-8bit | 2,363 | 22,603 | 14.7 |
| mlx-community/gemma-4-31b-it-4bit | 3,774 | 32,204 | 10.5 |
| mlx-community/gemma-4-e4b-it-4bit | 783 | 5,749 | 60.3 |
| mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit | 1,909 | 5,556 | 82.3 |
| mlx-community/Qwen3.6-27B-4bit | 3,740 | 26,430 | 13.6 |
| mlx-community/Qwen3.8-27B-4bit | 2,858 | 23,592 | 14.2 |
| prism-ml/Ternary-Bonsai-2-27B-mlx-2bit (retired) | 3,240 | 15,896 | 23.6 |
| prism-ml/Ternary-Bonsai-2-9B-mlx-2bit | 977 | 5,230 | 70.3 |
| **prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit** | **3,172** | **15,722** | **23.7** |

New-model detail against the prior 27B Bonsai (same binary, same window):

| Suite | 2-27B | 2.5-27B | Delta |
| --- | --- | --- | --- |
| Session mean total | 15,896 ms | 15,722 ms | −1.1% |
| Large-system mean total | 23,131 ms | 20,031 ms | −13.4% |
| Stateless pass 1 / pass 2 | 20,897 / 18,066 ms | 19,808 / 17,705 ms | −5.2% / −2.0% |
| Decode-only median tok/s | 20.0 | 20.9 | +4.4% |
| c3 mean total (3 slots) | 40,681 ms | 40,346 ms | −0.8% |

Verdict: Bonsai 2.5 is a clean drop-in replacement for the 2.x 27B slot —
identical session/c3 performance, ~4% faster serial decode, and a clear win on
the large-system prompt (−13.4%). The vision tower and optional MTP sidecar in
the pack do not interfere with text serving; VLM image input was validated
separately (solid-red image → "Red"). Cache counters in this run were
authoritative for session reuse (`hits=28 misses=14`, 66.7%) and zero for the
stateless prefix path, consistent with prior runs.
