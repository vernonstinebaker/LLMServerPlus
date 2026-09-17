#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT="${PORT:-5802}"
MODEL="${MODEL:-mlx-community/Qwen3.8-27B-4bit}"
MODELS_DIR="${MODELS_DIR:-/Volumes/EnvoyUltra/models}"
WIRED_MB="${WIRED_MB:-32768}"
DATE_TAG="${DATE_TAG:-$(date +%Y-%m-%d)}"
RUN_ID="${RUN_ID:-disk-cache-restart}"
CONFIG_DIR="${CONFIG_DIR:-/tmp/llmtest-disk-cache-${DATE_TAG}}"
DISK_DIR="${CONFIG_DIR}/disk-cache"
RESULTS_DIR="${ROOT}/results"
SERVER_PID=""
SERVER_LOG="${CONFIG_DIR}/server.log"

mkdir -p "${CONFIG_DIR}" "${DISK_DIR}" "${RESULTS_DIR}"

write_config() {
  local enable_disk="$1"
  python3 - <<PY
import json, pathlib
enable_disk = "${enable_disk}" == "true"
path = pathlib.Path("${CONFIG_DIR}") / "config.json"
path.write_text(json.dumps({
    "port": ${PORT},
    "modelsDirectory": "${MODELS_DIR}",
    "localWiredLimitMB": ${WIRED_MB},
    "maxConcurrentInferenceSlots": 1,
    "maxCachedModels": 1,
    "enableDiskCache": enable_disk,
    "diskCacheDirectory": "${DISK_DIR}",
    "diskCacheMaxGB": 10,
    "maxPrefixCachesPerModel": 2,
    "maxPrefixKeyTokens": 512,
    "runtimeProfile": "balanced",
}, indent=2) + "\n")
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
  printf 'Server failed to become healthy within 180s\n' >&2
  return 1
}

start_server() {
  write_config true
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
  if curl -sf -X POST "http://127.0.0.1:${PORT}/v1/shutdown" >/dev/null 2>&1; then
    :
  fi
  if [[ -n "${SERVER_PID}" ]]; then
    wait "${SERVER_PID}" 2>/dev/null || true
  fi
  SERVER_PID=""
  sleep 2
}

run_bench() {
  local label="$1"
  shift
  local prefix="${RESULTS_DIR}/${DATE_TAG}-${RUN_ID}-${label}"
  env PYTHONUNBUFFERED=1 \
    LLMSP_BASE="http://127.0.0.1:${PORT}" \
    python3 "${ROOT}/Scripts/benchmark/benchmark_models.py" \
    --base-url "http://127.0.0.1:${PORT}" \
    --model "${MODEL}" \
    --max-tokens 300 \
    --pause-seconds 3 \
    --timeout 600 \
    --concurrency 1 \
    --prompt-profile large-system \
    --output-prefix "${prefix}" \
    "$@"
}

fetch_cache_stats() {
  curl -sf "http://127.0.0.1:${PORT}/v1/diagnostics/cache" || echo '{}'
}

summarize_ttft() {
  local json_path="$1"
  python3 - <<PY
import json, pathlib, sys
path = pathlib.Path("${json_path}")
if not path.exists():
    print("missing", file=sys.stderr)
    sys.exit(1)
data = json.loads(path.read_text())
models = data.get("summaries") or []
if not models:
    print("no models", file=sys.stderr)
    sys.exit(1)
summary = models[0]
def as_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0
turns = data.get("turns") or []
first_turn_ttft = as_int(turns[0].get("ttft_ms")) if turns else 0
print(
    as_int(summary.get("mean_ttft_ms")),
    as_int(summary.get("mean_total_ms")),
    first_turn_ttft,
)
PY
}

printf '=== Phase 14 disk-cache restart bench ===\n'
printf 'config_dir=%s port=%s model=%s\n' "${CONFIG_DIR}" "${PORT}" "${MODEL}"

start_server
printf 'Warmup: 3-turn large-system session\n'
run_bench warmup
printf 'Cache stats after warmup: %s\n' "$(fetch_cache_stats)"

stop_server
printf 'Restarting server with disk cache enabled\n'
start_server
printf 'Post-restart: stateless pass 1 (large-system)\n'
run_bench post-restart --stateless --passes 1
printf 'Cache stats after post-restart pass: %s\n' "$(fetch_cache_stats)"

WARM_JSON="${RESULTS_DIR}/${DATE_TAG}-${RUN_ID}-warmup-c1.results.json"
RESTART_JSON="${RESULTS_DIR}/${DATE_TAG}-${RUN_ID}-post-restart-c1.results.json"

read -r WARM_MEAN_TTFT WARM_MEAN_TOTAL WARM_T1_TTFT < <(summarize_ttft "${WARM_JSON}")
read -r RESTART_MEAN_TTFT RESTART_MEAN_TOTAL RESTART_T1_TTFT < <(summarize_ttft "${RESTART_JSON}")

stop_server

printf 'Warmup mean TTFT=%s ms total=%s ms turn1=%s ms\n' \
  "${WARM_MEAN_TTFT}" "${WARM_MEAN_TOTAL}" "${WARM_T1_TTFT}"
printf 'Post-restart stateless mean TTFT=%s ms total=%s ms turn1=%s ms\n' \
  "${RESTART_MEAN_TTFT}" "${RESTART_MEAN_TOTAL}" "${RESTART_T1_TTFT}"

SUMMARY_JSON="${RESULTS_DIR}/${DATE_TAG}-${RUN_ID}-summary.json"
python3 - <<PY
import json, pathlib
summary = {
    "date": "${DATE_TAG}",
    "run_id": "${RUN_ID}",
    "model": "${MODEL}",
    "port": ${PORT},
    "config_dir": "${CONFIG_DIR}",
    "disk_cache_enabled": True,
    "warmup": {
        "artifact": "${WARM_JSON}",
        "mean_ttft_ms": ${WARM_MEAN_TTFT},
        "mean_total_ms": ${WARM_MEAN_TOTAL},
        "turn1_ttft_ms": ${WARM_T1_TTFT},
    },
    "post_restart_stateless": {
        "artifact": "${RESTART_JSON}",
        "mean_ttft_ms": ${RESTART_MEAN_TTFT},
        "mean_total_ms": ${RESTART_MEAN_TOTAL},
        "turn1_ttft_ms": ${RESTART_T1_TTFT},
    },
}
pathlib.Path("${SUMMARY_JSON}").write_text(json.dumps(summary, indent=2) + "\n")
print(json.dumps(summary, indent=2))
PY

printf 'Summary written to %s\n' "${SUMMARY_JSON}"
