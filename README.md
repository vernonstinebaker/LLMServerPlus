# LLMServerPlus

A lightweight local LLM server and remote provider proxy for macOS.

## About

LLMServerPlus focuses on two core capabilities:

1. **Local model serving** — Run MLX models on Apple Silicon with OpenAI-compatible and Anthropic-compatible API endpoints.
2. **Remote provider proxying** — Forward requests to cloud providers (OpenAI, Gemini, and any OpenAI-compatible endpoint) via API keys, presenting a unified local interface.

If you want a focused, minimal server for local inference and remote proxying, LLMServerPlus is for you.

## Two Binaries

LLMServerPlus ships as two independent binaries:

| Binary | Description |
|--------|-------------|
| `llmserverplus` | Pure CLI + server. Standalone, no GUI dependency. Accepts `serve`, `stop`, `list`, and other subcommands. Multiple instances can run concurrently on different ports. |
| `LLMServerPlusUI.app` | macOS menu bar application. Communicates with the server exclusively via HTTP. Bundles `llmserverplus` inside `Contents/MacOS/`. |

## Features

- Serve local MLX models from a configurable directory (default `~/MLXModels`)
- OpenAI-compatible endpoint: `POST /v1/chat/completions` (supports `max_completion_tokens` fallback and `"developer"` role)
- Anthropic-compatible endpoint: `POST /v1/messages`
- Gemini-compatible endpoint: `POST /v1beta/models/<model>:generateContent`
- Model listing: `GET /v1/models`
- Enriched health check: `GET /health` (version, uptime, ready resident models, slot/queue status)
- Read-only Prometheus telemetry: `GET /metrics` (`llmserverplus_*` local MLX metrics, auth matching `/v1/models`)
- Remote proxy to OpenAI, Gemini, Anthropic, or any OpenAI-compatible provider
- MCP stdio and Streamable HTTP servers, with tool counts and a chevron
  disclosure of tools in the menu bar Settings MCP tab
- Multiple concurrent server instances on different ports

## Model Compatibility

LLMServerPlus automatically handles certain model format differences:

**Gemma 4 unified models**: Gemma 4 bundles with `model_type: "gemma4_unified"`, including `gemma-4-12B-it-8bit` and `gemma-4-12B-it-bf16`, are supported by the reconciled vMLX pin. Both variants have loaded and completed local benchmark runs. Older benchmark records that list them as unsupported remain historical context only. Architecture support remains even when specific on-disk bundles are not present.

**Muse Glimmer and Nemotron Lightning**: `mlx-community/Muse-Glimmer-30B-4bit` and `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` have both completed live local generation. Muse Glimmer is detected as a VLM and its Onyx/ATEM protocol correctly separates framed reasoning and response text in the batch runtime. Nemotron Lightning supports its `layers_block_type` configuration and ignores its unused `mtp.*` prediction head during load.

**Qwen4 MoE**: `mlx-community/Qwen4-35B-A3B-4bit` (`qwen4_moe`) is supported via the direct generation path with native schema-guided XML tool-call parameter coercion (`xml_function` coerces declared integers, booleans, arrays, and objects to native JSON types in `tool_calls[].function.arguments`) and `reasoning_effort` template forwarding (e.g. `"reasoning_effort": "low"` keeps `<think>` open while shortening reasoning).

The server also auto-detects vision models from `processor_config.json` (in addition to the standard `preprocessor_config.json`), which is required for Gemma4 model bundles that ship only the former.

**Prism ternary packs** (e.g. `prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`): registered under `prism_hadamard_qwen35`. Weights carry a Hadamard-rotated basis and require a manifest-driven activation transform at load; the server applies it and refuses to load any pack whose manifest fails fail-safe validation. The pack ships a vision tower but is served through the text path (vision routing requires a future VLM registration pass — Phase 54.6 in `PLAN.md`).

**Flint models** (e.g. `RecursiveSI/flint-int4`): registered as `flint`. The Flint architecture ships in the bundled `vmlx-swift-lm`, but the fork does not register it in `LLMTypeRegistry`, so LLMServerPlus registers it at load time in `Sources/Inference/FlintModelRegistration.swift`. Delete that file when the fork registers `flint` itself. Flint also needs mixed-precision quantization: every weight in the published int4 bundle is 4-bit/64 except `model.embed_tokens`, which is 8-bit/64 affine, so the bundle's `config.json` carries `quantization."model.embed_tokens": {"bits": 8, "group_size": 64}`. Without that entry the loader builds a 4-bit embedding and rejects the checkpoint's 8-bit tensor with a `Mismatched parameter model.embed_tokens.weight ... shape` error. Architecture support remains even when a specific on-disk Flint bundle is not present.

**Supported local model types** (from the bundled `vmlx-swift-lm` registries; `flint` is registered by the app at load time):

- LLM: acereason, afmoe, apertus, baichuan_m1, bailing_moe, bitnet, cohere, deepseek_v2, deepseek_v3, ernie4_5, exaone4, falcon_h1, flint, gemma, gemma2, gemma3, gemma3_text, gemma3n, gemma4, gemma4_text, gemma4_unified, glm4, glm4_moe, glm4_moe_lite, gpt_oss, granite, granitemoehybrid, helium, hunyuan_v1_dense, internlm2, jamba, lfm2, lfm2_moe, lfm3, lille-130m, llama, mamba2, mellum, mimo, mimo_v2_flash, minicpm, minimax, mistral, mistral3, mixtral, nanochat, nanbeige, nemotron_h, nemotron_h_puzzle, nemotron_labs_diffusion, olmo2, olmo3, olmoe, openelm, phi, phi3, phimoe, prism_hadamard_qwen35, qwen2, qwen3, qwen3_5, qwen3_5_moe, qwen3_5_text, qwen3_8, qwen3_8_moe, qwen3_8_text, qwen3_moe, qwen3_next, qwen4_exp, qwen4_moe, qwen4_moe_text, ricursive, smollm3, starcoder2
- VLM: diffusion_gemma, fastvlm, gemma3, gemma4, gemma4_unified, glm_ocr, granite_docling, idefics3, inkling2, inkling2_loop, lfm2_vl, lfm3_vl, llava_qwen2, mistral3, muse_glimmer, paligemma, pixtral, prism_hadamard_qwen35, qwen2_5_vl, qwen2_vl, qwen3_5, qwen3_5_moe, qwen3_8, qwen3_8_moe, qwen3_vl, qwen3_vl_moe, qwen4_exp, qwen4_moe, smolvlm

These lists reflect what the bundled `vmlx-swift-lm` can load and may lag the registry. Support is decided at load time by that registry, not by a pre-flight check: model discovery lists all local bundles, and a model whose `model_type` is not registered fails when first loaded for a request, returning a descriptive error such as `Unsupported model type: <model_type>` (or a configuration-decoding error when a registered `model_type`'s schema has evolved).

## Anthropic Compatibility

LLMServerPlus fully supports the Anthropic Messages API format at `POST /v1/messages`, including compatibility with providers and gateways that expose Anthropic-style endpoints for non-Anthropic models.

The important restriction is narrower: LLMServerPlus should not be used as a direct proxy to Anthropic's own Claude service because of Anthropic licensing and usage terms. Anthropic-format compatibility itself is supported and intentional.

## Requirements

- macOS 26 or later
- Apple Silicon (M1 or later)
- MLX-compatible models downloaded to `~/MLXModels` (or configured directory)

## Installation

Build from source:

```bash
git clone https://github.com/vernonstinebaker/LLMServerPlus.git
cd llmserverplus
swift build -c release
```

For the macOS menu bar app with live MLX inference:

```bash
Scripts/xcode-mlx.sh build
```

## MLX Build Caveat

Live local MLX inference requires an Xcode or `xcodebuild` build of `llmserverplus`.

Why: upstream `mlx-swift` does not bundle the required Metal shader resources for plain SwiftPM command-line builds. A binary from `swift build` compiles, but raw `swift test` MLX runtime tests and live inference can fail with a `default metallib` loading error. Use the Xcode-backed command below for the complete test suite.

Recommended workflow for real local inference:

```bash
Scripts/xcode-mlx.sh build
Scripts/xcode-mlx.sh run serve --port 5801 --models-dir /path/to/models --expose
```

If `Scripts/xcode-mlx.sh build` fails before compilation starts:

```bash
sudo xcodebuild -runFirstLaunch
```

`swift build` and `swift test` are the correct tools for normal development and local validation; no CI is configured for this repository.

The current production runtime pair is official `ml-explore/mlx-swift`
**0.33.1**, pinned at revision `4838dd67987ffb10bfa75005cdf5f8766171d3e8`,
with `vernonstinebaker/mlx-swift-lm` revision
`8382da063ffba4381138d20a9f63143f1f45e294` on
**`llmserverplus/mlx-swift-0.33.1`** (upstream `mlx-swift-lm` through `0566fdf7`,
plus the app's batching, cache-coordination, speculative-decoding, and Flint
support), shipped as the `2026-12-26` release together with the MCP
streamed-response crash fix. Rollback pair: vMLX `c1b5586` (upstream through
`4ad90763`, the `2026-12-21` DMG) with the same mlx-swift pin; one step
further back, `326c1e2` (upstream through `dd9d655`). The direct mlx-swift
dependency uses `traits: []` to omit the unused
JACCL/Thunderbolt-5 RDMA backend. `swift-jinja` is **3.4.0**.
`docs/mlx-upstream-migration-plan.md` for the migration history.

Use this split:

- `swift test` for normal package tests that do not require live MLX inference
- `Scripts/xcode-mlx.sh test` for MLX-backed package tests
- `Scripts/xcode-mlx.sh test-ui` for macOS UI tests

`Scripts/xcode-mlx.sh test` uses
`prism-ml/Ternary-Bonsai-2-9B-mlx-2bit` under `LLM_MODELS_DIR`
(default: `$HOME/MLXModels`)
for its live two-request Metal test (the previous Phi-4-mini default was
removed from disk on 2026-12-04). Set `LLM_MODELS_DIR` to use another model
root, or `LLMSERVERPLUS_TEST_MODEL_PATH` to select an exact model directory.
The carried-session suite additionally uses
`LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH` (default placeholder:
`/path/to/models/mlx-community/Qwen3.8-27B-4bit`); set it to a real local Qwen
model when running the complete live gate. Tests whose model path is absent
skip, so configure both variables before treating a run as a live gate.

## Usage

### CLI

```bash
llmserverplus serve                          # Start the server (default port 5801)
llmserverplus serve --port 5802              # Start on a custom port
llmserverplus serve --models-dir /my/models  # Override models directory
llmserverplus serve --expose                 # Allow LAN connections (bind 0.0.0.0)
llmserverplus list                           # List available local models (fast listing scan)
llmserverplus list --validate                # Full validation scan (shards, tokenizer, unsupported reasons)
llmserverplus status                         # Check server status
llmserverplus stop                           # Stop the running server
llmserverplus reload                         # Reload config without restart (or send SIGHUP; SIGTERM/SIGINT shut down gracefully)
```

Full CLI and HTTP API reference: see [API.md](API.md).

### Multiple Instances

Each `llmserverplus serve` process is fully independent. Run any number of instances concurrently by specifying different ports:

```bash
# Long-running primary
llmserverplus serve --port 5801 --models-dir /path/to/models --expose &

# Ephemeral test instance with isolated config
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest llmserverplus serve --port 5802 &
```

To stop a specific instance use its port directly:

```bash
curl -X POST http://127.0.0.1:5802/v1/shutdown
```

### Menu Bar App

The `LLMServerPlusUI.app` menu bar app automatically starts the bundled `llmserverplus` binary and provides quick access to status, settings, and logs. When you quit the app while the server is running, you are prompted to either keep the server running or stop it first. The MCP Settings tab shows each configured server's tool count and a chevron disclosure of the tool list. Health polls update connection status and counts without dropping those names.

**Port conflict detection**: Before launching, the app checks whether the configured port is available. If it's already in use, an error is shown and the launch is blocked.

**Unexpected termination**: If the server process exits unexpectedly, the app reports the exit status and retries up to five times with bounded exponential backoff. Explicit stops and cancellations do not restart it.

**Launch at login**: Opt-in via Settings (uses macOS Login Items / `SMAppService`). The app launches on next login and follows its normal server lifecycle workflow.

**Log rotation**: Server logs are appended to `~/.llmserverplus/server.log` (not truncated on restart; created with mode `0600` when missing) and rotated to `server.log.1` when they exceed 5 MB.

## Remote Providers

```bash
# Add a provider
llmserverplus provider add openai https://api.openai.com/v1 sk-...
llmserverplus provider add gemini https://generativelanguage.googleapis.com/v1beta AIza...
llmserverplus provider add openrouter https://openrouter.ai/api/v1 sk-or-...

# List / test / remove
llmserverplus providers
llmserverplus provider test openai
llmserverplus provider remove openai
```

Once configured, provider models appear in `GET /v1/models/remote` as `<provider>/<model-id>` and can be used in any API request. Chat requests identify themselves with `User-Agent: llmserverplus/<version>` and carry a per-conversation session id as both `x-opencode-session` and `CommandCode-Session-Id` (from the inbound conversation header, the body `session_id`, or a stable key derived from the conversation), so gateways such as OpenCode Go and Command Code accept them without extra configuration; a `headers` entry on the provider pins either session header.

## MCP

LLMServerPlus can connect to external MCP servers so their tools are surfaced through the main API.

### MCP Hub

`llmserverplus` can also act as a small MCP hub for remote clients on the same private network.

- Host role: connect to local stdio or remote streamable HTTP MCP servers, aggregate their tools, and expose them over HTTP
- Remote client role: initialize against the host, list host tools, and invoke them through the hub
- MCP transport endpoint: `/mcp`
- Current `GET /mcp` behavior: the hub does not offer an SSE stream and returns `405 Method Not Allowed`

This setup assumes network transport security is handled externally by your VPN or private network. If `authToken` is configured, remote clients must also send `Authorization: Bearer <token>`.

### Remote Client Setup

Typical host plus remote-client flow:

1. Start `llmserverplus` on the host with a reachable private-network address.
2. Configure one or more MCP servers on the host.
3. Open `llmservercontrol` on iPhone, iPad, or another Mac and point it at the host URL.
4. If the host has `authToken` configured, enter the same bearer token in `llmservercontrol` Settings.
5. Use the MCP tab in `llmservercontrol` to:
   - browse configured MCP servers
   - search tools by task or intent text
   - open tool detail
   - invoke the selected tool remotely through the host

Recommended host launch example:

```bash
swift run llmserverplus serve \
  --port 5801 \
  --models-dir /path/to/models \
  --expose
```

Recommended remote-client settings example:

- Server URL: `http://<hostname-or-ip>:5801`
- Auth token: recommended even over a private network; if the host config uses `authToken`, remote clients must send the same bearer token

Known MVP limitations:

- Remote MCP transport is `POST /mcp`. `GET` and `DELETE /mcp` return `405 Method Not Allowed` because the stateless hub does not offer SSE or session termination.
- Tool search is lexical ranking only.
- The mobile client currently focuses on simple string-argument forms generated from the tool schema.
- Network security is expected to come from your private network unless you add your own reverse proxy or TLS termination.

Host-side note for app-bundled stdio MCP servers:

- If an MCP stdio `command` points inside a macOS `.app` bundle, `llmserverplus` now prelaunches that app bundle before starting the configured MCP binary.
- This is intended for generic app-bundled MCP servers, not just `iMCP`.
- For `iMCP`, the companion `iMCP.app` still provides the Bonjour-advertised service that `imcp-server` expects. The host now launches it automatically on cold start when the configured command points at `iMCP.app/Contents/MacOS/imcp-server`.

Example host-native MCP workflow with `iMCP`:

1. Configure `iMCP` on the host with `command` set to the path of `imcp-server` inside `iMCP.app`.
2. Start `llmserverplus` on a privately reachable address.
3. In `llmservercontrol`, set the host URL and bearer token.
4. Search for host-native tools such as reminders, calendars, maps, or weather in the MCP tab.
5. Open the tool detail and invoke it remotely through the host.

For stdio servers, store the executable path in `command` and pass each CLI token separately in `arguments` rather than packing a shell string.

```bash
llmserverplus mcp add-stdio webdav /path/to/webdav-mcp \
  --env WEBDAV_URL=http://your-webdav.example:8080/remote.php/dav/files/user/ \
  --env WEBDAV_USERNAME=your-username \
  --env WEBDAV_PASSWORD=your-password

llmserverplus mcp add-http playwright http://127.0.0.1:8931/mcp

llmserverplus mcp servers
llmserverplus mcp remove webdav
```

MCP HTTP bridge endpoints:

```bash
curl http://127.0.0.1:5801/mcp/tools
curl -X POST http://127.0.0.1:5801/mcp/call \
  -H 'Content-Type: application/json' \
  -d '{"name":"tool_name","arguments":{}}'

curl -X POST http://127.0.0.1:5801/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":"1","method":"tools/list","params":{}}'
```

Use `/mcp` for remote MCP clients. Keep `/mcp/tools` and `/mcp/call` for admin, diagnostics, and simple manual testing.

## Client Recipes

### OpenCat

- Provider type: custom OpenAI-compatible
- Base URL: `http://127.0.0.1:5801/v1`
- API key: any non-empty value (unless `authToken` is set)
- Model: exact id from `GET /v1/models`

### Claude Code

```bash
export ANTHROPIC_BASE_URL=http://127.0.0.1:5801
export ANTHROPIC_AUTH_TOKEN=dummy
```

### Cursor

- OpenAI base URL: `http://127.0.0.1:5801/v1`
- API key: any non-empty value
- Model name: any id from `GET /v1/models`

## Configuration

Config file: `~/.llmserverplus/config.json`

Override location:

```bash
LLMSERVERPLUS_CONFIG_DIR=/custom/dir llmserverplus serve
LLMSERVERPLUS_CONFIG_PATH=/custom/config.json llmserverplus serve
```

## Testing

```bash
swift test                          # Compiles package tests; raw MLX runtime tests need staged Metal resources
make test                           # Same, via Scripts/swift-test-safe.sh (cleans up orphaned test helpers on exit)
make clean                          # Removes .build, .build-xcode, and .build-periphery (preserves .build-release)

# MLX-backed package tests (builds with Xcode, stages Metal resources, then runs swift test --skip-build)
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test --filter LiveInferenceIntegrationTests

# macOS UI tests
Scripts/xcode-mlx.sh test-ui

# Real MCP tests (opt-in)
LLMSERVERPLUS_ENABLE_REAL_MCP_TESTS=1 swift test --filter MCPIntegrationTests
```

## Benchmarking

The local inference benchmark harness lives under `Scripts/benchmark/`.

Runtime diagnostics are available through read-only `/v1/diagnostics/runtime`,
`/v1/diagnostics/models`, `/v1/diagnostics/memory`, and
`/v1/diagnostics/benchmarks` endpoints. Benchmark artifacts remain owned by the
harness; until the server authors a result itself, the benchmark endpoint returns
an explicit `no_result` state. Cache counters are raw and limited, not an
authoritative cache hit rate.

Primary entry point:

```bash
Scripts/benchmark/run_bench.sh
```

Use `run_bench.sh` as the benchmark CLI. The Python file in the same directory
is internal implementation. The shell wrapper translates environment variables
(`LLMSP_BASE`, `PASSES`, `PAUSE`, etc.) to CLI flags for the Python script.
Extra CLI flags passed to `run_bench.sh` are forwarded directly.

Useful modes:

```bash
# Default 3-turn session-reuse benchmark for the documented local matrix
Scripts/benchmark/run_bench.sh

# Documented remote frontier-model session-reuse benchmark
BENCHMARK_SUITE=remote Scripts/benchmark/run_bench.sh

# Same entry point, direct CLI-flag style
Scripts/benchmark/run_bench.sh \
  --base-url "http://127.0.0.1:5802" \
  --model "mlx-community/Qwen3.8-27B-4bit"

# Against a specific server (run_bench.sh reads LLMSP_BASE env var)
LLMSP_BASE=http://127.0.0.1:5802 Scripts/benchmark/run_bench.sh

# Large-system-prompt benchmark
PROMPT_PROFILE=large-system \
OUT_PREFIX="$PWD/results/llmserverplus-large-system" \
Scripts/benchmark/run_bench.sh

# Stateless two-pass prefix-cache benchmark
# Uses a deterministic 2-turn prompt set so it fits the default
# maxPrefixCachesPerModel=2 retention budget.
STATELESS=1 \
PASSES=2 \
OUT_PREFIX="$PWD/results/llmserverplus-stateless-prefix" \
Scripts/benchmark/run_bench.sh

# Opt-in SSD disk cache (cross-restart prefix retention)
# Enable in config.json or settings: enableDiskCache=true,
# diskCacheDirectory under ~/.llmserverplus, diskCacheMaxGB=10.
# Requires server restart; inspect /v1/diagnostics/cache for disk-tier hits.
# Restart benchmark: Scripts/benchmark/run_disk_cache_restart_bench.sh

# Agent serving preset (runtimeProfile=agent, Qwen 3.8 MTP)
# See docs/agent-serving.md and config/agent-serving.example.json
BENCHMARK_PRESET=agent LLMSP_BASE=http://127.0.0.1:5802 Scripts/benchmark/run_bench.sh

# Compare Qwen3.6 DFlash against autoregressive decoding (keep the server profile off).
# Official z-lab DFlash exists upstream for Qwen3.6-27B, but the local
# z-lab/Qwen3.6-27B-DFlash sidecar was removed from disk on 2026-12-04
# (unwired in production; the 4-bit target remains). Re-download the sidecar
# before running the draft commands below. Qwen 3.8 DFlash 2 exists
# upstream but is not a supported local runtime path yet.
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.6-27B-4bit
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.6-27B-4bit \
  --draft-strategy dflash --draft-model z-lab/Qwen3.6-27B-DFlash

# Repeat with DDTree (also requires the sidecar on disk)
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.6-27B-4bit \
  --draft-strategy ddtree --draft-model z-lab/Qwen3.6-27B-DFlash

# Decode-only tok/s (serial vs MTP). First token is TTFT; remaining tokens
# over (total - TTFT) are decode tok/s. Defaults to port 5802.
LLMSP_BASE=http://127.0.0.1:5802 Scripts/benchmark/run_decode_bench.sh
DRAFT_STRATEGY=mtp DRAFT_MODEL=mlx-community/Qwen3.8-27B-MTP-4bit BLOCK_SIZE=4 \
  LLMSP_BASE=http://127.0.0.1:5802 Scripts/benchmark/run_decode_bench.sh
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.8-27B-4bit
Scripts/benchmark/run_bench.sh --model mlx-community/Qwen3.8-27B-4bit \
  --draft-strategy mtp --draft-model mlx-community/Qwen3.8-27B-MTP-4bit

# Run the configured remote-provider matrix. Provider credentials stay in the
# server configuration or environment; never place them in this command.
BENCHMARK_SUITE=remote Scripts/benchmark/run_bench.sh
```

Artifacts are written as `<prefix>.results.json` and `<prefix>.results.csv`.

For live MLX inference benchmarking, use the Xcode-built binary path described above rather than a plain `swift build` executable.

Benchmark-backed summary of what actually improved and what did not:

- `docs/local-inference-performance.md`
- `NEW-BASELINE.md`

Latest benchmark notes:

- `results/2026-05-19-fullscope-session-c3-fixed-c1.results.json`
- `results/2026-05-19-fullscope-large-system-c3-fixed-seq-c1.results.json`
- `results/2026-05-19-fullscope-stateless-c3-fixed-seq-c1.results.json`
- Compared with the older `2026-04-24` full-Xcode baseline, these reruns are much faster.
- Compared with the stronger `2026-05-17` vmlx-fixed session benchmark, they are slightly slower, so the latest rerun is best interpreted as a stability recovery rather than a new performance high.
- Historic `2026-06-06` session-reuse benchmark (2 passes, 10 models, port 5802): 8/10 passed; the two `gemma4_unified` failures predate the reconciled vMLX pin and are no longer current behavior. TTFT: Phi-4-mini ~1.4s, Ternary-Bonsai ~1.8s, Nemotron-3 ~2.5s, GLM-4.7 ~2.9s, Phi-4-reasoning-plus ~3.9s, DeepSeek-R1 32B ~5.0s, gemma-4-31B ~5.1s, Qwen3.6 27B ~5.1s.
- MiniMax M3 now validates after provider configuration correction and key replacement, but the complete remote matrix has not been rerun with that corrected configuration. Treat remote results as pending until that credential-free harness run completes.

## Releases

Builds are date-versioned: `CFBundleShortVersionString` is the commit date
(`YYYY-MM-DD`, UTC) and `CFBundleVersion` is the short commit. The About panel
renders it as `2026-10-23 (build <commit>)`.

- `docs/releases/v0.6.1.md`
- `docs/releases/v0.6.0.md`
- `docs/releases/v0.5.4.md`
- `docs/releases/v0.5.3.md`

## License and support

This project is licensed under the MIT License (see LICENSE.md). The software is provided "as is", without warranty of any kind, including merchantability or fitness for a particular purpose. There is no guarantee of ongoing development, maintenance, or support.
