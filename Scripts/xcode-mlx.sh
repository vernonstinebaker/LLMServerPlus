#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="$ROOT/LLMServerPlus.xcodeproj"
DERIVED_DATA_PATH="$ROOT/.build-xcode"
SCHEME="LLMServerPlusUI"
DESTINATION="platform=macOS"
CONFIGURATION="Debug"

# Parse --release flag from any position
ARGS=()
for arg in "$@"; do
  if [[ "$arg" == "--release" ]]; then
    CONFIGURATION="Release"
  else
    ARGS+=("$arg")
  fi
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

SWIFTPM_CONFIGURATION="$(printf '%s' "$CONFIGURATION" | tr '[:upper:]' '[:lower:]')"

ensure_project() {
  if [[ -d "$PROJECT_PATH" ]]; then
    return
  fi

  if ! command -v xcodegen >/dev/null 2>&1; then
    printf 'Missing %s and xcodegen is not installed. Run `brew install xcodegen` and `xcodegen generate`.\n' "$PROJECT_PATH" >&2
    exit 1
  fi

  (
    cd "$ROOT"
    xcodegen generate >/dev/null
  )
}

build() {
  ensure_project
  xcodebuild -project "$PROJECT_PATH" -scheme "$SCHEME" -destination "$DESTINATION" -configuration "$CONFIGURATION" -derivedDataPath "$DERIVED_DATA_PATH" -skipPackagePluginValidation -skipMacroValidation ARCHS=arm64 build
}

build_for_testing() {
  ensure_project
  xcodebuild -project "$PROJECT_PATH" -scheme "$SCHEME" -destination "$DESTINATION" -configuration "$CONFIGURATION" -derivedDataPath "$DERIVED_DATA_PATH" -skipPackagePluginValidation -skipMacroValidation ARCHS=arm64 build-for-testing
}

binary_path() {
  printf '%s\n' "$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/llmserverplus"
}

framework_path() {
  printf '%s\n' "$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/PackageFrameworks"
}

swiftpm_build_dir() {
  local candidates=(
    "$ROOT/.build/arm64-apple-macosx/$SWIFTPM_CONFIGURATION"
    "$ROOT/.build/$SWIFTPM_CONFIGURATION"
  )

  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -d "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  printf 'Missing SwiftPM %s build directory under %s/.build\n' "$SWIFTPM_CONFIGURATION" "$ROOT" >&2
  exit 1
}

stage_swiftpm_metal_resources() {
  local source="$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
  local build_dir
  local test_bundle
  local test_macos_dir
  local test_bundle_resources

  [[ -f "$source" ]] || { printf 'Missing MLX metallib at %s\n' "$source" >&2; exit 1; }

  build_dir="$(swiftpm_build_dir)"
  cp "$source" "$build_dir/mlx.metallib"

  mkdir -p "$build_dir/mlx-swift_Cmlx.bundle/Contents/Resources"
  cp "$source" "$build_dir/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"

  for test_bundle in "$build_dir"/*.xctest; do
    test_macos_dir="$test_bundle/Contents/MacOS"
    [[ -d "$test_macos_dir" ]] || continue
    cp "$source" "$test_macos_dir/mlx.metallib"
    codesign --force --sign - "$test_macos_dir/mlx.metallib"

    test_bundle_resources="$test_bundle/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources"
    mkdir -p "$test_bundle_resources"
    cp "$source" "$test_bundle_resources/default.metallib"
  done
}

swift_test_safe() {
  "$ROOT/Scripts/swift-test-safe.sh" "$@"
}

live_test_model_path() {
  local models_directory="${LLM_MODELS_DIR:-/Volumes/EnvoyUltra/models}"
  printf '%s\n' "${LLMSERVERPLUS_TEST_MODEL_PATH:-$models_directory/lmstudio-community/Phi-4-mini-reasoning-MLX-4bit}"
}

xctestrun_path() {
  local matches=()
  while IFS= read -r path; do
    matches+=("$path")
  done < <(compgen -G "$DERIVED_DATA_PATH/Build/Products/*.xctestrun")

  [[ ${#matches[@]} -gt 0 ]] || { printf 'Missing xctestrun file under %s/Build/Products\n' "$DERIVED_DATA_PATH" >&2; exit 1; }
  printf '%s\n' "${matches[0]}"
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
  Scripts/xcode-mlx.sh build [--release]
  Scripts/xcode-mlx.sh env [--release]
  Scripts/xcode-mlx.sh run [--release] <llmserverplus args...>
  Scripts/xcode-mlx.sh test [--release] [swift test args...]
  Scripts/xcode-mlx.sh test-ui [--release]
  Scripts/xcode-mlx.sh test-ui-interactive [--release]

The test command uses lmstudio-community/Phi-4-mini-reasoning-MLX-4bit under
LLM_MODELS_DIR (default: /Volumes/EnvoyUltra/models). Override the exact model
path with LLMSERVERPLUS_TEST_MODEL_PATH.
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
  test)
    shift
    build
    require_build_outputs
    test_model_path="$(live_test_model_path)"
    swift_build_args=(swift build --build-tests)
    if [[ "$SWIFTPM_CONFIGURATION" == "release" ]]; then
      swift_build_args+=( -c release -Xswiftc -enable-testing -Xswiftc -D -Xswiftc ENABLE_TESTING )
    fi
    "${swift_build_args[@]}"
    stage_swiftpm_metal_resources
    if [[ $# -eq 0 ]]; then
      LLMSERVERPLUS_XCODE_BINARY="$(binary_path)" LLMSERVERPLUS_XCODE_FRAMEWORKS="$(framework_path)" LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS="1" LLMSERVERPLUS_SWIFTPM_CONFIGURATION="$SWIFTPM_CONFIGURATION" LLMSERVERPLUS_TEST_MODEL_PATH="$test_model_path" swift_test_safe --skip-build --skip LiveInferenceIntegrationTests
      LLMSERVERPLUS_XCODE_BINARY="$(binary_path)" LLMSERVERPLUS_XCODE_FRAMEWORKS="$(framework_path)" LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS="1" LLMSERVERPLUS_SWIFTPM_CONFIGURATION="$SWIFTPM_CONFIGURATION" LLMSERVERPLUS_TEST_MODEL_PATH="$test_model_path" swift_test_safe --skip-build --filter LiveInferenceIntegrationTests
    else
      LLMSERVERPLUS_XCODE_BINARY="$(binary_path)" LLMSERVERPLUS_XCODE_FRAMEWORKS="$(framework_path)" LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS="1" LLMSERVERPLUS_SWIFTPM_CONFIGURATION="$SWIFTPM_CONFIGURATION" LLMSERVERPLUS_TEST_MODEL_PATH="$test_model_path" swift_test_safe --skip-build "$@"
    fi
    ;;
  test-ui)
    ui_test_args=(--filter SettingsViewTests)
    if [[ "$SWIFTPM_CONFIGURATION" == "release" ]]; then
      ui_test_args=(-c release "${ui_test_args[@]}")
    fi
    swift_test_safe "${ui_test_args[@]}"
    ;;
  test-ui-interactive)
    build_for_testing
    xcodebuild -xctestrun "$(xctestrun_path)" -destination "$DESTINATION" test-without-building
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
