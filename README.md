# LLMServerPlus

A lightweight local LLM server and remote provider proxy for macOS.

## About

LLMServerPlus is inspired by [Osaurus](https://github.com/anomalyco/osaurus), an excellent all-in-one local AI platform. While Osaurus provides a broad feature set — agents, memory, sandbox VMs, plugins, voice, and more — LLMServerPlus focuses on two core capabilities:

1. **Local model serving** — Run MLX models on Apple Silicon with OpenAI-compatible and Anthropic-compatible API endpoints.
2. **Remote provider proxying** — Forward requests to cloud providers (OpenAI, Gemini) via API keys, presenting a unified local interface.

If you need the full suite of agentic AI features, use Osaurus. If you want a focused, minimal server for local inference and remote proxying, LLMServerPlus is for you.

## Features

- Serve local MLX models from `~/MLXModels`
- OpenAI-compatible endpoint: `POST /v1/chat/completions`
- Anthropic-compatible endpoint: `POST /v1/messages`
- Model listing: `GET /v1/models`
- Remote proxy to **OpenAI** and **Gemini** via API keys
- MCP stdio server for integration with Claude Desktop, Cursor, and other MCP clients
- WebSocket relay for internet exposure
- Minimal macOS menu bar app

## Anthropic Compatibility

LLMServerPlus fully supports the Anthropic Messages API format at `POST /v1/messages`, including compatibility with providers and gateways that expose Anthropic-style endpoints for non-Anthropic models.

The important restriction is narrower: LLMServerPlus should not be used as a direct proxy to Anthropic's own Claude service because of Anthropic licensing and usage terms. Anthropic-format compatibility itself is supported and intentional.

## Requirements

- macOS 15 or later
- Apple Silicon (M1 or later)
- MLX-compatible models downloaded to `~/MLXModels`

## Installation

TBD

## MLX Build Caveat

Live local MLX inference currently requires an Xcode or `xcodebuild` build of `llmserverplus`.

Why: upstream `mlx-swift` does not bundle the required Metal shader resources for plain SwiftPM command-line builds, so a binary produced only by `swift build` may compile and most tests may pass, but live inference can still fail at runtime with a `default metallib` loading error.

Recommended workflow for real local inference:

```bash
xcodebuild -scheme LLMServerPlus -destination 'platform=macOS' build
```

Convenience helper:

```bash
Scripts/xcode-mlx.sh build
Scripts/xcode-mlx.sh run serve --models-dir /Volumes/EnvoyUltra/models
Scripts/xcode-mlx.sh test-live
```

If `Scripts/xcode-mlx.sh build` fails before compilation starts with an Xcode plug-in or first-launch error, repair the local Xcode command line environment first:

```bash
sudo xcodebuild -runFirstLaunch
```

That is a machine-level Xcode installation issue, not a problem in `llmserverplus` itself.

`swift build` and `swift test` are still useful for normal development and automated verification, but use the Xcode-built binary when you want to actually run local MLX models.

## Usage

### CLI

```bash
llmserverplus serve              # Start the server (default port 11434)
llmserverplus serve --port 8080  # Start on a custom port
llmserverplus list               # List available local models
llmserverplus status             # Check server status
llmserverplus stop               # Stop the running server
```

### Menu Bar App

The menu bar app starts the server automatically and provides quick access to status, settings, and logs.

## MCP

LLMServerPlus can both expose its own MCP stdio server and connect to external MCP servers so their tools can be surfaced through the main API.

Available MCP HTTP endpoints:

- `GET /mcp/health`
- `GET /mcp/tools`
- `POST /mcp/call`

### MCP CLI

```bash
llmserverplus mcp servers
llmserverplus mcp add-stdio webdav ~/bin/webdav-mcp \
  --env WEBDAV_URL=http://orangepi:8080/remote.php/dav/files/bot/ \
  --env WEBDAV_USERNAME=bot \
  --env WEBDAV_PASSWORD=bot
llmserverplus mcp add-stdio vikunja ~/bin/vikunja-mcp \
  --env VIKUNJA_URL=https://plan.agility.plus \
  --env VIKUNJA_TOKEN=$VIKUNJA_TOKEN
llmserverplus mcp add-http playwright http://vdsmini:8931/mcp
llmserverplus mcp remove webdav
```

`~/...` command paths are expanded before the server is launched, so the examples above can be pasted directly.

### Bootstrap Examples

WebDAV stdio server:

```bash
llmserverplus mcp add-stdio webdav ~/bin/webdav-mcp \
  --env WEBDAV_URL=http://orangepi:8080/remote.php/dav/files/bot/ \
  --env WEBDAV_USERNAME=bot \
  --env WEBDAV_PASSWORD=bot
```

Vikunja stdio server:

```bash
export VIKUNJA_TOKEN=your-token
llmserverplus mcp add-stdio vikunja ~/bin/vikunja-mcp \
  --env VIKUNJA_URL=https://plan.agility.plus \
  --env VIKUNJA_TOKEN=$VIKUNJA_TOKEN
```

Playwright streamable HTTP server:

```bash
llmserverplus mcp add-http playwright http://vdsmini:8931/mcp
```

After configuration, inspect the registered tool catalog:

```bash
curl http://127.0.0.1:11434/mcp/tools
```

And call a tool through the HTTP bridge:

```bash
curl -X POST http://127.0.0.1:11434/mcp/call \
  -H 'Content-Type: application/json' \
  -d '{"name":"vikunja_get_current_user","arguments":{}}'
```

### Real MCP Test Coverage

The default test suite keeps MCP integration tests hermetic. Real subprocess and remote MCP tests are opt-in through environment variables:

```bash
LLMSERVERPLUS_ENABLE_REAL_MCP_TESTS=1 \
LLMSERVERPLUS_MCP_VIKUNJA_URL=https://plan.agility.plus \
LLMSERVERPLUS_MCP_VIKUNJA_TOKEN=$VIKUNJA_TOKEN \
LLMSERVERPLUS_MCP_WEBDAV_URL=http://orangepi:8080/remote.php/dav/files/bot/ \
LLMSERVERPLUS_MCP_WEBDAV_USERNAME=bot \
LLMSERVERPLUS_MCP_WEBDAV_PASSWORD=bot \
swift test --filter MCPIntegrationTests
```

Optional overrides:

- `LLMSERVERPLUS_MCP_VIKUNJA_COMMAND` to point at a non-default `vikunja-mcp` binary
- `LLMSERVERPLUS_MCP_WEBDAV_COMMAND` to point at a non-default `webdav-mcp` binary
- `LLMSERVERPLUS_MCP_PLAYWRIGHT_URL` to override the default Playwright MCP endpoint

## Client Recipes

### OpenCat

OpenCat works best against the OpenAI-compatible API surface.

- Provider type: custom OpenAI-compatible provider
- Base URL: `http://127.0.0.1:11434/v1`
- API key: any non-empty value unless you enabled `authToken` in `llmserverplus`
- Model: use an exact id from `GET /v1/models`, such as `mlx-community/...` or `lmstudio-community/...`

Quick sanity check:

```bash
curl http://127.0.0.1:11434/v1/models
```

### Claude Code

Claude Code can target a custom Anthropic-format gateway by overriding the base URL.

```bash
export ANTHROPIC_BASE_URL=http://127.0.0.1:11434
export ANTHROPIC_AUTH_TOKEN=dummy
```

Use a local model id exposed by `llmserverplus` when the client lets you choose a model. The Anthropic-compatible endpoint is `POST /v1/messages`.

Quick sanity check:

```bash
curl -X POST http://127.0.0.1:11434/v1/messages \
  -H 'content-type: application/json' \
  -H 'x-api-key: dummy' \
  -H 'anthropic-version: 2023-06-01' \
  -d '{"model":"lmstudio-community/Phi-4-mini-reasoning-MLX-4bit","max_tokens":32,"messages":[{"role":"user","content":"Reply with OK."}]}'
```

### Cursor

For Cursor, add `llmserverplus` as an OpenAI-compatible provider.

- OpenAI base URL: `http://127.0.0.1:11434/v1`
- API key: any non-empty value unless auth is enabled
- Model name: one of the model ids returned by `GET /v1/models`

If Cursor insists on listing models itself, start by confirming the server responds correctly:

```bash
curl http://127.0.0.1:11434/v1/models
```

## UI Automation

The default `swift test` suite covers the menu bar UI state and onboarding/settings logic through `Tests/UITests/MenuBarViewModelTests.swift` and covers end-to-end HTTP behavior through the integration suites.

For app-process menu bar automation, use an Xcode-built binary and enable the live UI pass explicitly:

```bash
Scripts/xcode-mlx.sh build
LLMSERVERPLUS_ENABLE_APP_UI_TESTS=1 swift test --filter MenuBarAppProcessTests
```

That live UI automation path is intentionally opt-in because it depends on a working macOS app runtime and a machine that allows menu bar process launch during tests.

## Live Smoke Tests

The default suite stays deterministic and mock-friendly. Real model smoke tests are opt-in.

Local MLX smoke tests:

```bash
Scripts/xcode-mlx.sh build
export LLMSERVERPLUS_XCODE_BINARY="$PWD/.build-xcode/Build/Products/Debug/llmserverplus"
export LLMSERVERPLUS_XCODE_FRAMEWORKS="$PWD/.build-xcode/Build/Products/Debug/PackageFrameworks"
swift test --filter LiveInferenceIntegrationTests
```

Optional real remote provider smoke test through OpenRouter free models:

```bash
export LLMSERVERPLUS_ENABLE_REAL_REMOTE_PROVIDER_TESTS=1
export LLMSERVERPLUS_OPENROUTER_API_KEY=your-openrouter-key
export LLMSERVERPLUS_OPENROUTER_MODEL=meta-llama/llama-3.3-8b-instruct:free
swift test --filter LiveInferenceIntegrationTests
```

## Configuration

TBD

## License

[MIT](LICENSE.md)
