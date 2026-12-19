#!/usr/bin/env bash
set -euo pipefail

# Primary benchmark entrypoint for humans.
#
# Usage:
#   Scripts/benchmark/run_bench.sh [benchmark_models.py flags]
#
# If flags are provided, they are passed through directly to the underlying
# Python harness. If no flags are provided, the script builds the argument list
# from the environment variables below.
#
# Environment-variable mode overrides:
#   LLMSP_BASE (default http://127.0.0.1:5801)
#   MAXTOK (default 300)
#   PAUSE (default 3)
#   TIMEOUT (default 300)
#   CONCURRENCY (default 1 — number of simultaneous sessions per model)
#   OUT_PREFIX (default ./results/llmserverplus-<suite>-session-benchmark)
#   BENCHMARK_SUITE (default local; local or remote)
#   BENCHMARK_PRESET (optional agent or llmchat-long-context; composes defaults)
#   MODELS (optional comma-separated model ids; overrides the selected suite)
#   PROMPTS_FILE (optional file with exactly three prompts)
#   SYSTEM_PROMPT_FILE (optional file containing a system prompt)
#   PROMPT_PROFILE (default default; valid: default, large-system, llmchat-long-context)
#   INCLUDE_REASONING (default 1; set to 0 for legacy content-only accounting)
#   STATELESS (default 0)
#   PASSES (default 1)
#   DRAFT_STRATEGY (optional dflash, ddtree, or mtp)
#   DRAFTER_PATH (optional path below the server models directory)
#   DRAFT_MODEL (optional drafter model id)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

PYTHON_BIN=${PYTHON_BIN:-"python3"}
BENCH="${ROOT_DIR}/Scripts/benchmark/benchmark_models.py"

# Ornith 1.5 35B-A3B is intentionally absent: the published checkpoint is
# unquantized bfloat16 at ~65 GB, which exceeds this host's 64 GB of physical
# memory, so it is swap-bound (~0.002 tok/s) rather than incompatible. It is a
# supported `qwen3_5_moe` architecture; see docs/benchmark-matrix.md.
# Removed from LOCAL_MODELS (no longer on disk, 2026-11-06): Nemotron-3-Nano-30B,
# Muse-Glimmer-30B, Ternary-Bonsai-8B. Added: gemma-4-e4b-it-4bit,
# Ternary-Bonsai-2-9B-mlx-2bit. Removed 2026-11-25:
# Ternary-Bonsai-2-27B-mlx-2bit (8 GB) — superseded by 2.5-27B-mlx-2bit.
# Added 2026-12-01: Inkling-2-Mini-4bit (inkling2_loop, upstream #821,
# absorbed in the v0.9.6 lane; live-load verified before matrix inclusion).
# Library slim-down 2026-12-04: removed on-disk (host model management,
# not compatibility): Phi-4-mini, Phi-4-reasoning-plus, LFM2.5-24B,
# gemma-4-12B/31b/e4b, flint-int4. Matrix grew to 10 models on 2026-12-19:
# joaoalvarenga/Muse-Glimmer-1.5-30B-5bit-mlx (muse_glimmer) and
# mlx-community/Qwen4-35B-A3B-4bit (qwen4_moe, upstream #870). Qwen4 serving
# requires >= f44819c (pin 326c1e2 + the thinking-flag/KV-carve-out/
# direct-route fixes); older binaries return empty completions for it.
# Removed from disk 2026-12-04 (never in LOCAL_MODELS; DFlash 2 unsupported):
# mlx-community/Qwen3.8-27B-DFlash2-4bit, -b4, -badlayer,
# z-lab/Qwen3.8-27B-DFlash2, arbora-anon/arbora-qwen3.8-27b-drafter.
# Do not add them to LOCAL_MODELS.
# Removed from disk and LOCAL_MODELS 2026-12-04 (no real non-test use):
# Phi-4-mini-reasoning-MLX-4bit, Phi-4-reasoning-plus-MLX-4bit,
# gemma-4-12B-it-8bit, gemma-4-31b-it-4bit, gemma-4-e4b-it-4bit.
# RecursiveSI/flint-int4 was never in LOCAL_MODELS; removed from disk 2026-12-04.
# Removed from disk and LOCAL_MODELS 2026-12-04:
# mlx-community/LFM2.5-24B-A2B-OptiQ-4bit (no real non-test use).
# Never in LOCAL_MODELS; also removed from disk 2026-12-04:
# mlx-community/Qwen3-4B-Instruct-2507-4bit,
# z-lab/Qwen3.6-27B-DFlash (unwired official sidecar for Qwen3.6-27B-4bit;
# the 4-bit target remains). The empty z-lab/ parent was removed.
LOCAL_MODELS="joaoalvarenga/Muse-Glimmer-1.5-30B-5bit-mlx,lmstudio-community/GLM-4.7-Flash-MLX-6bit,mlx-community/Inkling-2-Mini-4bit,mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit,mlx-community/Qwen3.6-27B-4bit,mlx-community/Qwen3.6-35B-A3B-4bit,mlx-community/Qwen3.8-27B-4bit,mlx-community/Qwen4-35B-A3B-4bit,prism-ml/Ternary-Bonsai-2-9B-mlx-2bit,prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit"
REMOTE_MODELS="MiniMax/MiniMax-M3,z.AI/glm-5.2,DeepSeek/deepseek-v4-flash,OpenCode Go/qwen3.8-max,OpenCode Go/kimi-k3"

if [[ $# -gt 0 ]]; then
  exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" "$@"
fi

LLMSP_BASE=${LLMSP_BASE:-"http://127.0.0.1:5801"}
MAXTOK_WAS_SET=${MAXTOK+x}
TIMEOUT_WAS_SET=${TIMEOUT+x}
MAXTOK=${MAXTOK:-300}
PAUSE=${PAUSE:-3}
TIMEOUT=${TIMEOUT:-300}
CONCURRENCY=${CONCURRENCY:-1}
BENCHMARK_SUITE=${BENCHMARK_SUITE:-"local"}
BENCHMARK_PRESET=${BENCHMARK_PRESET:-""}
case "${BENCHMARK_SUITE}" in
  local) DEFAULT_MODELS="${LOCAL_MODELS}" ;;
  remote) DEFAULT_MODELS="${REMOTE_MODELS}" ;;
  *)
    printf 'BENCHMARK_SUITE must be local or remote, got: %s\n' "${BENCHMARK_SUITE}" >&2
    exit 2
    ;;
esac
OUT_PREFIX=${OUT_PREFIX:-"${ROOT_DIR}/results/llmserverplus-${BENCHMARK_SUITE}-session-benchmark"}
MODELS=${MODELS:-"${DEFAULT_MODELS}"}
PROMPTS_FILE=${PROMPTS_FILE:-""}
SYSTEM_PROMPT_FILE=${SYSTEM_PROMPT_FILE:-""}
PROMPT_PROFILE=${PROMPT_PROFILE:-"default"}
INCLUDE_REASONING=${INCLUDE_REASONING:-1}
STATELESS=${STATELESS:-0}
PASSES=${PASSES:-1}
DRAFT_STRATEGY=${DRAFT_STRATEGY:-""}
DRAFTER_PATH=${DRAFTER_PATH:-""}
DRAFT_MODEL=${DRAFT_MODEL:-""}

if [[ -n "${BENCHMARK_PRESET}" ]]; then
  case "${BENCHMARK_PRESET}" in
    agent)
      MODELS="mlx-community/Qwen3.8-27B-4bit"
      PROMPT_PROFILE="large-system"
      DRAFT_STRATEGY="mtp"
      DRAFT_MODEL="mlx-community/Qwen3.8-27B-MTP-4bit"
      if [[ "${OUT_PREFIX}" == "${ROOT_DIR}/results/llmserverplus-${BENCHMARK_SUITE}-session-benchmark" ]]; then
        OUT_PREFIX="${ROOT_DIR}/results/llmserverplus-agent-preset-benchmark"
      fi
      ;;
    llmchat-long-context)
      MODELS="mlx-community/Qwen3.8-27B-4bit"
      PROMPT_PROFILE="llmchat-long-context"
      if [[ -z "${MAXTOK_WAS_SET}" ]]; then
        MAXTOK=128
      fi
      if [[ -z "${TIMEOUT_WAS_SET}" ]]; then
        TIMEOUT=30
      fi
      if [[ "${OUT_PREFIX}" == "${ROOT_DIR}/results/llmserverplus-${BENCHMARK_SUITE}-session-benchmark" ]]; then
        OUT_PREFIX="${ROOT_DIR}/results/llmserverplus-llmchat-long-context-benchmark"
      fi
      ;;
    *)
      printf 'BENCHMARK_PRESET must be agent or llmchat-long-context when set, got: %s\n' "${BENCHMARK_PRESET}" >&2
      exit 2
      ;;
  esac
fi

ARGS=(
  --base-url "${LLMSP_BASE}"
  --max-tokens "${MAXTOK}"
  --pause-seconds "${PAUSE}"
  --timeout "${TIMEOUT}"
  --concurrency "${CONCURRENCY}"
  --output-prefix "${OUT_PREFIX}"
  --prompt-profile "${PROMPT_PROFILE}"
  --passes "${PASSES}"
)

if [[ -n "${MODELS}" ]]; then
  IFS=',' read -ra M_ARR <<< "${MODELS}"
  for m in "${M_ARR[@]}"; do
    ARGS+=(--model "$m")
  done
fi

if [[ -n "${PROMPTS_FILE}" ]]; then
  ARGS+=(--prompts-file "${PROMPTS_FILE}")
fi

if [[ -n "${SYSTEM_PROMPT_FILE}" ]]; then
  ARGS+=(--system-prompt-file "${SYSTEM_PROMPT_FILE}")
fi

if [[ "${INCLUDE_REASONING}" == "0" ]]; then
  ARGS+=(--no-include-reasoning)
fi

if [[ "${STATELESS}" == "1" ]]; then
  ARGS+=(--stateless)
fi

if [[ -n "${DRAFT_STRATEGY}" ]]; then
  ARGS+=(--draft-strategy "${DRAFT_STRATEGY}")
fi

if [[ -n "${DRAFTER_PATH}" ]]; then
  ARGS+=(--drafter-path "${DRAFTER_PATH}")
fi

if [[ -n "${DRAFT_MODEL}" ]]; then
  ARGS+=(--draft-model "${DRAFT_MODEL}")
fi

exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" "${ARGS[@]}"
