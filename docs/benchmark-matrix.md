# Benchmark Matrix

This is the authoritative benchmark target list for LLMServerPlus. Run the
local and remote suites sequentially against an isolated server. Store the
resulting JSON and CSV artifacts with the benchmark date in `results/`.

## Local Models

These are the supported local compatibility targets that remain on disk. The
unavailable DeepSeek-R1 32B is intentionally excluded.

- `AtomicChat/ornith-9b-MLX-8bit`
- `lmstudio-community/GLM-4.7-Flash-MLX-6bit`
- `lmstudio-community/NVIDIA-Nemotron-3-Nano-30B-A3B-MLX-4bit`
- `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit`
- `lmstudio-community/Phi-4-reasoning-plus-MLX-4bit`
- `mlx-community/gemma-4-12B-it-8bit`
- `mlx-community/gemma-4-12B-it-bf16`
- `mlx-community/gemma-4-31b-it-4bit`
- `mlx-community/Muse-Glimmer-30B-4bit`
- `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit`
- `mlx-community/Qwen3.6-27B-8bit`
- `prism-ml/Ternary-Bonsai-8B-mlx-2bit`

The DFlash drafter is not an independently runnable benchmark target. DFlash
and DDTree are validated by the dedicated live speculative-decoding integration
test and targeted benchmarks using `mlx-community/Qwen3.5-27B-4bit` and
`z-lab/Qwen3.5-27B-DFlash`.

## Remote Models

Benchmark the current frontier model for each configured provider. Verify each
exact provider-prefixed model ID through `GET /v1/models` before running the
suite because providers can rename or withdraw models.

- MiniMax: `MiniMax/MiniMax-M3`
- z.ai: `z.AI/glm-5.2`
- DeepSeek: `DeepSeek/deepseek-v4-flash`
- Aliyun: `Aliyun - Qwen/qwen3.8-max`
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

## Latest Run: 2026-08-12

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

## Procedure

1. Start an Xcode-built release server on an unused port with the normal local
   configuration and model directory.
2. Confirm all selected model IDs are present in `GET /v1/models`.
3. Run `Scripts/benchmark/run_bench.sh` once per suite with explicit `MODELS`.
4. Record unavailable models as skipped with the provider error; do not silently
   substitute a different model.
5. Shut down the isolated server with `POST /v1/shutdown` when complete.
