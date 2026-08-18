#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT="${PORT:-5802}"
MODELS_DIR="${MODELS_DIR:-/Volumes/EnvoyUltra/models}"
WIRED_MB="${WIRED_MB:-32768}"
DATE_TAG="${DATE_TAG:-$(date +%Y-%m-%d)}"
CONFIG_DIR="${CONFIG_DIR:-/tmp/llmtest-agent-preset-${DATE_TAG}}"
RESULTS_DIR="${ROOT}/results"
SERVER_PID=""
SERVER_LOG="${CONFIG_DIR}/server.log"

mkdir -p "${CONFIG_DIR}" "${RESULTS_DIR}"

write_balanced_config() {
  python3 - <<PY
import json, pathlib
path = pathlib.Path("${CONFIG_DIR}") / "config.json"
path.write_text(json.dumps({
    "port": ${PORT},
    "modelsDirectory": "${MODELS_DIR}",
    "localWiredLimitMB": ${WIRED_MB},
    "runtimeProfile": "balanced",
    "speculativeDecodingProfile": "off",
    "maxConcurrentInferenceSlots": 1,
    "maxCachedModels": 1,
    "maxPrefixCachesPerModel": 2,
    "maxPrefixKeyTokens": 512,
}, indent=2) + "\n")
PY
}

write_agent_config() {
  cp "${ROOT}/config/agent-serving.example.json" "${CONFIG_DIR}/config.json"
  python3 - <<PY
import json, pathlib
path = pathlib.Path("${CONFIG_DIR}") / "config.json"
config = json.loads(path.read_text())
config.update({
    "port": ${PORT},
    "modelsDirectory": "${MODELS_DIR}",
    "localWiredLimitMB": ${WIRED_MB},
})
path.write_text(json.dumps(config, indent=2) + "\n")
PY
}

wait_for_health() {
  local deadline=$((SECONDS + 180))
  while (( SECONDS < deadline )); do
    if curl -sf "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}

start_server() {
  : >"${SERVER_LOG}"
  (
    cd "${ROOT}"
    export LLMSERVERPLUS_CONFIG_DIR="${CONFIG_DIR}"
    exec "${ROOT}/Scripts/xcode-mlx.sh" run --release serve \
      --port "${PORT}" \
      --models-dir "${MODELS_DIR}" \
      --wired-limit "${WIRED_MB}" \
      >>"${SERVER_LOG}" 2>&1
  ) &
  SERVER_PID=$!
  wait_for_health
}

stop_server() {
  curl -sf -X POST "http://127.0.0.1:${PORT}/v1/shutdown" >/dev/null 2>&1 || true
  if [[ -n "${SERVER_PID}" ]]; then
    wait "${SERVER_PID}" 2>/dev/null || true
  fi
  SERVER_PID=""
  sleep 2
}

printf '=== Agent serving preset benchmark ===\n'

write_balanced_config
start_server
printf 'Balanced profile (autoregressive, large-system)\n'
LLMSP_BASE="http://127.0.0.1:${PORT}" \
  MODELS="mlx-community/Qwen3.8-27B-4bit" \
  PROMPT_PROFILE=large-system \
  OUT_PREFIX="${RESULTS_DIR}/${DATE_TAG}-agent-preset-balanced-c1" \
  "${ROOT}/Scripts/benchmark/run_bench.sh"
stop_server

write_agent_config
start_server
printf 'Agent preset (runtimeProfile=agent, MTP, large-system)\n'
BENCHMARK_PRESET=agent \
  LLMSP_BASE="http://127.0.0.1:${PORT}" \
  OUT_PREFIX="${RESULTS_DIR}/${DATE_TAG}-agent-preset-agent-c1" \
  "${ROOT}/Scripts/benchmark/run_bench.sh"
stop_server

printf 'Artifacts:\n'
printf '  %s\n' "${RESULTS_DIR}/${DATE_TAG}-agent-preset-balanced-c1.results.json"
printf '  %s\n' "${RESULTS_DIR}/${DATE_TAG}-agent-preset-agent-c1.results.json"
