# LLMServerPlus — New Benchmark Baseline

**Date:** 2026-04-05
**Git commit:** `ea4c9e635c0507fa78bc377c2e783e8948ad6716`
**Server:** Xcode build (`.build-xcode`), port 5801, `LLMServerPlusUI.app`
**Hardware:** Apple Silicon (local MLX inference)

This supersedes `BENCHMARK-BASELINE.md`. The old baseline used a different script
(`ITER=2, WARMUP=1, MAXTOK=96`, single-turn isolation) and is not comparable to
the results here.

---

## Methodology

**Script:** `Scripts/benchmark/benchmark_models.py`
**Protocol:** 3-turn stateful conversation per session (growing context each turn)
**Parameters:** `MAXTOK=300`, `CONCURRENCY=1`, `SESSIONS=1`
**Metric notes:**
- TTFT = time to first token (first streaming `content` delta received)
- Total = wall time for the full response stream
- chars/s = total output characters across all 3 turns / sum of total_ms × 1000
- Turn 1 is always a cold start (model load from disk); turns 2–3 are warm

**Re-run command:**
```bash
cd Scripts/benchmark
MAXTOK=300 CONCURRENCY=1 python3 benchmark_models.py \
  --host http://127.0.0.1:5801 \
  --output-prefix ../../results/llmserverplus-new-baseline-c1
```

---

## Model Status

| Model | Status | Notes |
|---|---|---|
| `lmstudio-community/GLM-4.7-Flash-MLX-6bit` | **Working** | Produces content normally |
| `mlx-community/Qwen3.5-9B-MLX-4bit` | **Working** | Produces content normally |
| `mlx-community/Qwen3.5-27B-4bit` | **Working** | Produces content normally |
| `mlx-community/Qwen3.5-27B-8bit` | **Working** | Produces content normally |
| `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` | **Reasoning — not captured** | All tokens emitted as `reasoning_content`; `content` field is empty. TTFT unmeasurable. See note below. |
| `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit` | **Reasoning — not captured** | Same as above. |
| `mlx-community/gemma-4-26b-a4b-it-4bit` | **Unsupported** | Server returns `unsupportedModelType("gemma4")` — architecture not yet implemented in the MLX inference layer. |
| `mlx-community/gemma-4-31b-it-4bit` | **Unsupported** | Same error as above. |
| `prism-ml/Bonsai-8B-mlx-1bit` | **Unsupported** | Server returns error: 1-bit quantization not supported (supported: 2–8 bit). |

---

## Performance Results — Working Models

### Summary (all 3 turns combined)

| Model | Mean TTFT (ms) | Mean Total (ms) | p50 Total (ms) | p95 Total (ms) | chars/s |
|---|---:|---:|---:|---:|---:|
| GLM-4.7-Flash-MLX-6bit | 4,227 | 17,594 | 14,980 | 23,143 | 50.3 |
| Qwen3.5-9B-MLX-4bit | 3,653 | 14,655 | 15,140 | 15,478 | 82.9 |
| Qwen3.5-27B-4bit | 8,461 | 38,397 | 39,505 | 41,575 | 31.7 |
| Qwen3.5-27B-8bit | 12,126 | 57,156 | 56,890 | 58,662 | 23.1 |

### Per-turn breakdown

| Model | Turn | TTFT (ms) | Total (ms) | Output chars |
|---|---:|---:|---:|---:|
| GLM-4.7-Flash-MLX-6bit | 1 (cold) | 10,061 | 23,143 | 1,372 |
| GLM-4.7-Flash-MLX-6bit | 2 | 1,227 | 14,659 | 1,260 |
| GLM-4.7-Flash-MLX-6bit | 3 | 1,395 | 14,980 | 1,281 |
| Qwen3.5-9B-MLX-4bit | 1 (cold) | 3,516 | 13,346 | 1,214 |
| Qwen3.5-9B-MLX-4bit | 2 | 3,975 | 15,478 | 1,199 |
| Qwen3.5-9B-MLX-4bit | 3 | 3,468 | 15,140 | 1,382 |
| Qwen3.5-27B-4bit | 1 (cold) | 6,538 | 34,111 | 1,226 |
| Qwen3.5-27B-4bit | 2 | 10,156 | 41,575 | 1,300 |
| Qwen3.5-27B-4bit | 3 | 8,690 | 39,505 | 1,204 |
| Qwen3.5-27B-8bit | 1 (cold) | 16,602 | 58,662 | 1,244 |
| Qwen3.5-27B-8bit | 2 | 10,511 | 56,890 | 1,352 |
| Qwen3.5-27B-8bit | 3 | 9,266 | 55,916 | 1,324 |

**Warm TTFT** (turns 2+3 only, excluding cold-start load):

| Model | Warm TTFT avg (ms) |
|---|---:|
| GLM-4.7-Flash-MLX-6bit | 1,311 |
| Qwen3.5-9B-MLX-4bit | 3,722 |
| Qwen3.5-27B-4bit | 9,423 |
| Qwen3.5-27B-8bit | 9,889 |

---

## Notes on Non-Working Models

### Phi-4 reasoning models (reasoning content not captured)

`Phi-4-mini-reasoning-MLX-4bit` and `Phi-4-reasoning-plus-MLX-4bit` are chain-of-thought
models that emit all tokens into a `reasoning_content` field. The server strips `<think>`
tags from the `content` field and surfaces them as `reasoning_content` in the SSE stream.
The benchmark script reads `delta.get("content", "")` only and records 0 chars.

The models are functional — completion_tokens are non-zero and total_ms reflects real
inference time — but the current benchmark script cannot measure their output or TTFT.
A future revision of the benchmark script should capture `reasoning_content` for these models.

### gemma4 models (unsupported architecture)

`gemma-4-26b-a4b-it-4bit` and `gemma-4-31b-it-4bit` fail immediately with:
```json
{"error":{"message":"unsupportedModelType(\"gemma4\")","type":"server_error"}}
```
The `gemma4` architecture is not yet implemented in the MLX inference layer.
The benchmark reports HTTP 200 with 0 chars because the error is returned as a
valid (non-streaming) JSON body rather than an HTTP error code.

### Bonsai-8B-mlx-1bit (1-bit quantization unsupported)

Fails immediately with:
```json
{"error":{"message":"Model uses 1-bit quantization which is not supported by MLX (supported: 2, 3, 4, 5, 6, 8)","type":"server_error"}}
```

---

## Raw Artifacts

- `results/llmserverplus-new-baseline-c1.results.json` — full per-turn data + per-model summaries
- `results/llmserverplus-new-baseline-c1.results.csv` — same data in CSV form
