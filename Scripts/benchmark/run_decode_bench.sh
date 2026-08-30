#!/usr/bin/env bash
set -euo pipefail

# Decode-only benchmark entrypoint (serial vs speculative tok/s).
#
# Environment-variable mode overrides:
#   LLMSP_BASE (default http://127.0.0.1:5802)
#   MODELS (default mlx-community/Qwen3.8-27B-4bit)
#   MAXTOK (default 512)
#   TIMEOUT (default 300)
#   CONCURRENCY (default 1 — simultaneous decode-only sessions)
#   OUT_PREFIX (default ./results/llmserverplus-decode)
#   PROMPTS_FILE (default Scripts/benchmark/fixtures/decode_prompts.txt)
#   DRAFT_STRATEGY (optional dflash, ddtree, or mtp)
#   DRAFTER_PATH (optional path below the server models directory)
#   DRAFT_MODEL (optional drafter model id)
#   BLOCK_SIZE (optional request block_size)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

PYTHON_BIN=${PYTHON_BIN:-"python3"}
BENCH="${ROOT_DIR}/Scripts/benchmark/benchmark_models.py"

if [[ $# -gt 0 ]]; then
  exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" --decode-only "$@"
fi

LLMSP_BASE=${LLMSP_BASE:-"http://127.0.0.1:5802"}
MAXTOK=${MAXTOK:-512}
TIMEOUT=${TIMEOUT:-300}
CONCURRENCY=${CONCURRENCY:-1}
OUT_PREFIX=${OUT_PREFIX:-"${ROOT_DIR}/results/llmserverplus-decode"}
MODELS=${MODELS:-"mlx-community/Qwen3.8-27B-4bit"}
PROMPTS_FILE=${PROMPTS_FILE:-"${SCRIPT_DIR}/fixtures/decode_prompts.txt"}
DRAFT_STRATEGY=${DRAFT_STRATEGY:-""}
DRAFTER_PATH=${DRAFTER_PATH:-""}
DRAFT_MODEL=${DRAFT_MODEL:-""}
BLOCK_SIZE=${BLOCK_SIZE:-""}

ARGS=(
  --decode-only
  --base-url "${LLMSP_BASE}"
  --max-tokens "${MAXTOK}"
  --timeout "${TIMEOUT}"
  --concurrency "${CONCURRENCY}"
  --output-prefix "${OUT_PREFIX}"
  --prompts-file "${PROMPTS_FILE}"
)

IFS=',' read -ra M_ARR <<< "${MODELS}"
for m in "${M_ARR[@]}"; do
  ARGS+=(--model "$m")
done

if [[ -n "${DRAFT_STRATEGY}" ]]; then
  ARGS+=(--draft-strategy "${DRAFT_STRATEGY}")
fi

if [[ -n "${DRAFTER_PATH}" ]]; then
  ARGS+=(--drafter-path "${DRAFTER_PATH}")
fi

if [[ -n "${DRAFT_MODEL}" ]]; then
  ARGS+=(--draft-model "${DRAFT_MODEL}")
fi

if [[ -n "${BLOCK_SIZE}" ]]; then
  ARGS+=(--block-size "${BLOCK_SIZE}")
fi

exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" "${ARGS[@]}"
