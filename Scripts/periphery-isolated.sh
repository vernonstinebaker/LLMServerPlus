#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SCRATCH="${PERIPHERY_SCRATCH_PATH:-$ROOT/.build-periphery}"
REPORT="${PERIPHERY_REPORT_PATH:-$SCRATCH/periphery.json}"

mkdir -p "$SCRATCH"
INDEX_STORE="${PERIPHERY_INDEX_STORE_PATH:-$SCRATCH/index/store}"
mkdir -p "$INDEX_STORE"
swift build --build-tests --scratch-path "$SCRATCH" --enable-index-store \
  -Xswiftc -index-store-path -Xswiftc "$INDEX_STORE"

STORE=""
if [[ -n "$(find "$INDEX_STORE" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]]; then
  STORE="$INDEX_STORE"
else
  while IFS= read -r candidate; do
    STORE="$candidate"
    break
  done < <(find "$SCRATCH" -type d \( -path '*/index/store' -o -name DataStore \) 2>/dev/null | head -n 1)
fi

if [[ -z "$STORE" ]]; then
  printf 'periphery-isolated: no SwiftPM index store under %s\n' "$SCRATCH" >&2
  exit 1
fi

mkdir -p "$(dirname "$REPORT")"
periphery scan \
  --skip-build \
  --index-store-path "$STORE" \
  --format json \
  --disable-update-check \
  >"$REPORT"

python3 "$ROOT/Scripts/periphery-retain-check.py" "$REPORT"
