#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA_PATH="$ROOT/.build-xcode"
SCHEME="LLMServerPlusUI"
DESTINATION="platform=macOS"
CONFIGURATION="Debug"

build() {
  xcodebuild -scheme "$SCHEME" -destination "$DESTINATION" -configuration "$CONFIGURATION" -derivedDataPath "$DERIVED_DATA_PATH" build
}

binary_path() {
  printf '%s\n' "$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/llmserverplus"
}

framework_path() {
  printf '%s\n' "$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/PackageFrameworks"
}

require_build_outputs() {
  local binary
  local frameworks
  binary="$(binary_path)"
  frameworks="$(framework_path)"
  [[ -x "$binary" ]] || { printf 'Missing Xcode-built binary: %s\n' "$binary" >&2; exit 1; }
  [[ -d "$frameworks" ]] || { printf 'Missing Xcode framework path: %s\n' "$frameworks" >&2; exit 1; }
}

usage() {
  cat <<'EOF'
Usage:
  Scripts/xcode-mlx.sh build
  Scripts/xcode-mlx.sh env
  Scripts/xcode-mlx.sh run <llmserverplus args...>
  Scripts/xcode-mlx.sh test-live [swift test args...]
EOF
}

case "${1:-}" in
  build)
    build
    require_build_outputs
    ;;
  env)
    build
    require_build_outputs
    printf 'export LLMSERVERPLUS_XCODE_BINARY="%s"\n' "$(binary_path)"
    printf 'export LLMSERVERPLUS_XCODE_FRAMEWORKS="%s"\n' "$(framework_path)"
    printf 'export LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS="1"\n'
    ;;
  run)
    shift
    build
    require_build_outputs
    DYLD_FRAMEWORK_PATH="$(framework_path)" DYLD_LIBRARY_PATH="$(framework_path)" "$(binary_path)" "$@"
    ;;
  test-live)
    shift
    build
    require_build_outputs
    LLMSERVERPLUS_XCODE_BINARY="$(binary_path)" LLMSERVERPLUS_XCODE_FRAMEWORKS="$(framework_path)" LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS="1" swift test "$@"
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
