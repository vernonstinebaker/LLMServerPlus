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
#   OUT_PREFIX (default ./results/llmserverplus-session-benchmark)
#   MODELS (optional comma-separated model ids)
#   PROMPTS_FILE (optional file with exactly three prompts)
#   SYSTEM_PROMPT_FILE (optional file containing a system prompt)
#   PROMPT_PROFILE (default default; valid: default, large-system)
#   INCLUDE_REASONING (default 1; set to 0 for legacy content-only accounting)
#   STATELESS (default 0)
#   PASSES (default 1)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

PYTHON_BIN=${PYTHON_BIN:-"python3"}
BENCH="${ROOT_DIR}/Scripts/benchmark/benchmark_models.py"

if [[ $# -gt 0 ]]; then
  exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" "$@"
fi

LLMSP_BASE=${LLMSP_BASE:-"http://127.0.0.1:5801"}
MAXTOK=${MAXTOK:-300}
PAUSE=${PAUSE:-3}
TIMEOUT=${TIMEOUT:-300}
CONCURRENCY=${CONCURRENCY:-1}
OUT_PREFIX=${OUT_PREFIX:-"${ROOT_DIR}/results/llmserverplus-session-benchmark"}
MODELS=${MODELS:-""}
PROMPTS_FILE=${PROMPTS_FILE:-""}
SYSTEM_PROMPT_FILE=${SYSTEM_PROMPT_FILE:-""}
PROMPT_PROFILE=${PROMPT_PROFILE:-"default"}
INCLUDE_REASONING=${INCLUDE_REASONING:-1}
STATELESS=${STATELESS:-0}
PASSES=${PASSES:-1}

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

exec env PYTHONUNBUFFERED=1 "${PYTHON_BIN}" "${BENCH}" "${ARGS[@]}"
