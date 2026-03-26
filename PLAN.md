# LLMServerPlus Implementation Plan

## Overview

LLMServerPlus is a focused macOS application that serves local MLX models and proxies to remote providers. It exposes OpenAI-compatible and Anthropic-compatible API endpoints, runs as a menu bar app, and targets Claude Code, Cursor, and other AI clients as primary consumers.

**Scope:** Local model serving + remote provider proxying. Nothing else.

---

## Architecture

```
llmserverplus/
├── Package.swift
├── Sources/
│   ├── LLMServerPlus/            # Executable target (CLI + menu bar entry)
│   │   ├── CLI.swift             # Argument parsing (serve, stop, list, status)
│   │   └── MenuBarApp.swift      # SwiftUI @main, menu bar status item
│   ├── ServerCore/               # HTTP server, routing, API handlers
│   │   ├── Server.swift          # NIO bootstrap + channel pipeline
│   │   ├── Router.swift          # Path normalization + dispatch
│   │   ├── RequestHandler.swift  # Auth, CORS, handler delegation
│   │   ├── OpenAIHandler.swift   # /v1/chat/completions, /v1/models
│   │   ├── AnthropicHandler.swift # /v1/messages
│   │   └── SSEStream.swift       # SSE framing utilities
│   ├── Inference/                # Local MLX model serving
│   │   ├── ModelService.swift    # Protocol
│   │   ├── MLXService.swift      # MLX backend (from osaurus, adapted)
│   │   ├── ModelRuntime.swift    # Model lifecycle, KV cache, generation
│   │   ├── KVCacheStore.swift    # Two-tier cache (RAM + SSD)
│   │   ├── ModelDiscovery.swift  # Directory scanning, config parsing
│   │   └── RuntimeConfig.swift   # Auto-tuned generation parameters
│   ├── Providers/                # Remote provider proxying
│   │   ├── ProviderService.swift # Protocol
│   │   ├── OpenAIProvider.swift  # OpenAI-compatible proxy
│   │   ├── GeminiProvider.swift  # Gemini proxy
│   │   └── ProviderKeychain.swift # Key storage
│   ├── Models/                   # Shared DTOs and configuration
│   │   ├── OpenAIModels.swift    # Request/response types
│   │   ├── AnthropicModels.swift # Request/response types
│   │   ├── ServerConfig.swift    # Port, auth, origins, models dir
│   │   └── ModelInfo.swift       # Model metadata
│   └── Utils/                    # Cross-cutting utilities
│       ├── Keychain.swift        # Keychain wrapper
│       └── Logger.swift          # Logging
├── Tests/
│   ├── InferenceTests/
│   ├── ServerCoreTests/
│   ├── ProviderTests/
│   ├── ModelTests/
│   └── IntegrationTests/
└── .build/
```

**Dependencies (6):**
- `swift-nio` 2.88+ — HTTP server
- `mlx-swift` 0.29+ — Apple MLX bindings
- `mlx-swift-lm` — LLM/VLM model loading
- `swift-transformers` 1.1+ — HuggingFace Hub, tokenizers
- `IkigaJSON` 2.3+ — Fast JSON encoding/decoding
- `swift-sdk` (MCP 0.10+) — MCP protocol

---

## Implementation Phases

### Phase 1: Package & Model Discovery (MVP Foundation)

**Goal:** Get a Swift package compiling with model discovery working.

| # | Task | Details | Tests |
|---|------|---------|-------|
| 1.1 | Create `Package.swift` | 6 dependencies, 3 targets (LLMServerPlus, ServerCore, Inference, Providers, Models) | Compiles |
| 1.2 | Implement `ModelInfo` | Struct: id, name, path, size, format (safetensors). Codable. | Unit |
| 1.3 | Implement `ModelDiscovery` | Scan `<root>/<org>/<repo>/` for `config.json` + tokenizer + `*.safetensors`. Support custom root dir. Match Osaurus's `scanLocalModels()` pattern. | Unit: mock dirs, missing files, nested structure |
| 1.4 | Implement `ServerConfig` | Port (default 11434), models directory (default `~/MLXModels`), auth token, allowed origins, trust loopback. Persist to `~/.llmserverplus/config.json`. | Unit: defaults, persistence, round-trip |
| 1.5 | Implement directory selection | Accept custom models dir via CLI flag `--models-dir`, env var `LLM_MODELS_DIR`, or config file. If none specified, default to `~/MLXModels`. | Unit: precedence, fallback |
| 1.6 | Implement `CLI.swift` | Commands: `serve` (--port, --models-dir, --expose), `list`, `status`, `stop`. Use Swift Argument Parser or manual parsing. | Unit: arg parsing |
| 1.7 | Create `Models/` DTOs | OpenAI: `ChatCompletionRequest`, `ChatCompletionResponse`, `ChatCompletionChunk`, `ModelsResponse`, `OpenAIModel`. Anthropic: `AnthropicMessagesRequest`, `AnthropicMessagesResponse`, `AnthropicStreamEvent`. All Codable. | Unit: encode/decode round-trips |

### Phase 2: HTTP Server & OpenAI Endpoints

**Goal:** Serve `/v1/models` and `/v1/chat/completions` (non-streaming first).

| # | Task | Details | Tests |
|---|------|---------|-------|
| 2.1 | Implement `Server.swift` | NIO bootstrap, bind to port, channel pipeline (HTTPServerCodec, RequestHandler). | Integration: start/stop, port binding |
| 2.2 | Implement `Router.swift` | Normalize paths (strip `/v1`, `/api`, `/v1/api`). Dispatch by method+path to handler. | Unit: path normalization, route matching |
| 2.3 | Implement `RequestHandler.swift` | NIO `ChannelInboundHandler`. Apply CORS, apply auth, call Router, return response. | Unit: auth pass/fail, CORS headers |
| 2.4 | Implement `SSEStream.swift` | `data: {...}\n\n` framing. `writeContent`, `writeFinish`, `writeEnd`. Shared by OpenAI and Anthropic handlers. | Unit: frame format |
| 2.5 | Implement `OpenAIHandler` — `/v1/models` | List local models from `ModelDiscovery`. Return `ModelsResponse` JSON. | Integration: list models from mock dir |
| 2.6 | Implement `ModelService` protocol | `func listModels() -> [ModelInfo]`, `func streamChat(request:) -> AsyncThrowingStream<ChatCompletionChunk, Error>`, `func completeChat(request:) -> ChatCompletionResponse` | N/A (protocol) |
| 2.7 | Implement `MLXService` | Adapts `ModelRuntime` to `ModelService`. For MVP, stub with mock responses until Phase 4. | Unit: mock model responses |
| 2.8 | Implement `OpenAIHandler` — `/v1/chat/completions` | Parse request, route to `ModelService.streamChat` or `completeChat`, format SSE/JSON response. Non-streaming first, then streaming. | Integration: mock model, full round-trip |
| 2.9 | Implement `AnthropicHandler` — `/v1/messages` | Parse Anthropic request, convert to internal `ChatCompletionRequest` (same pattern as osaurus), route to `ModelService`, convert response back to Anthropic format. | Integration: format conversion round-trip |

### Phase 3: Remote Provider Proxying

**Goal:** Proxy to OpenAI and Gemini via API keys.

| # | Task | Details | Tests |
|---|------|---------|-------|
| 3.1 | Implement `ProviderService` protocol | `func chat(request:) async throws -> ChatCompletionResponse`, streaming variant. | N/A |
| 3.2 | Implement `ProviderKeychain` | Store/retrieve API keys per provider. Keychain-backed. | Unit: store, retrieve, delete |
| 3.3 | Implement `OpenAIProvider` | HTTP client to `https://api.openai.com/v1`. Forward requests, handle streaming (SSE passthrough). | Unit: mock HTTP responses |
| 3.4 | Implement `GeminiProvider` | HTTP client to Gemini API. Handle thinking mode, format conversion. | Unit: mock HTTP responses |
| 3.5 | Implement provider routing | `ModelServiceRouter.resolve(model:)` — if model name matches a local model, use `MLXService`; if it matches a remote provider model, use the appropriate `ProviderService`. | Unit: routing logic |
| 3.6 | Merge remote models into `/v1/models` | Aggregate local + remote provider model lists. | Integration: combined listing |

### Phase 4: MLX Inference Engine

**Goal:** Actually run local models. Port from osaurus.

Status: Mostly complete. The runtime, cache store, stream accumulator, tool detection, generation engine, `ModelRuntime`, `MLXService` wiring, and LLM/VLM dispatch are implemented and covered by unit/integration tests. Live local inference is verified with real models when the app is built with Xcode or `xcodebuild`, which is required because upstream `mlx-swift` does not produce Metal shader bundles for plain `swift build` command-line executables.

| # | Task | Details | Tests |
|---|------|---------|-------|
| 4.1 | Port `RuntimeConfig.swift` | Auto-tuned prefills step, max KV cache, quantization based on system RAM. | Done - `RuntimeConfigTests` |
| 4.2 | Port `KVCacheStore.swift` | Two-tier cache (hot RAM + cold SSD), LRU eviction, prefix caching. Parameterize cache directory. | Done - `KVCacheStoreTests` |
| 4.3 | Port `StreamAccumulator.swift` | Token accumulation, stop sequence detection, tool call detection. | Done - `StreamAccumulatorTests` |
| 4.4 | Port `ToolDetection.swift` | Streaming tool call detection from token stream. | Done - `ToolDetectionTests` |
| 4.5 | Port `MLXGenerationEngine.swift` | Prompt preparation, generation stream construction. | Done - `MLXGenerationEngineTests` |
| 4.6 | Implement `ModelRuntime.swift` | Model lifecycle (load, unload, cache), KV session management, `generateEventStream()`. Inject dependencies (cache dir, config, progress). | Done - `ModelRuntimeTests` + live smoke |
| 4.7 | Wire `MLXService` to real `ModelRuntime` | Replace mocks from Phase 2 with actual inference. | Done - `MLXServiceTests` + live smoke |
| 4.8 | Model loading dispatch | LLM vs VLM detection from `config.json`, appropriate factory selection. | Done - `ModelRuntimeTests` |

Notes:
- Live inference is verified against real local models using an Xcode-built `llmserverplus` binary plus MLX shader resources.
- For command-line development and CI, `swift build`/`swift test` remain useful for compile/test coverage, but SwiftPM-built executables cannot perform live MLX inference until upstream `mlx-swift` supports shader bundling for that workflow.

### Phase 5: MCP Server

**Goal:** Expose local inference as MCP tools for Claude Desktop/Cursor.

Status: Core MCP support is in place. The app now supports a stdio MCP server, HTTP MCP bridge endpoints, persisted MCP server configuration, CLI management, stdio subprocess MCP clients, and streamable HTTP MCP clients. Unit and integration coverage exists for handler wiring and tool invocation, with opt-in live coverage for Vikunja, WebDAV, and Playwright MCP servers.

| # | Task | Details | Tests |
|---|------|---------|-------|
 | 5.1 | Implement MCP stdio server | Use MCP SDK. Expose `chat_completion` tool. Handle `ListTools` and `CallTool`. | Done - `MCPIntegrationTests`, `MCPServiceTests` |
 | 5.2 | Implement HTTP-MCP endpoints | `GET /mcp/tools`, `POST /mcp/call` on the main server port. | Done - `MCPHandlerTests`, `MCPIntegrationTests` |
 | 5.3 | Add MCP server bootstrap flows | Document and support known stdio/HTTP MCP server setup from CLI/config so this can later surface in menu bar settings. | Done - README bootstrap examples + CLI/config persistence |
 | 5.4 | Add opt-in live MCP coverage | Verify real subprocess/remote MCP integrations without making default CI brittle. | Done - env-gated Vikunja/WebDAV/Playwright integration tests |

### Phase 6: Relay & Networking

**Goal:** Expose server to internet via WebSocket relay.

Status: Deferred unless a non-Tailscale remote-access requirement appears. For devices already on the same tailnet, direct access to `llmserverplus` over Tailscale covers the practical networking need with less complexity and lower maintenance risk than a custom relay.

| # | Task | Details | Tests |
|---|------|---------|-------|
| 6.1 | Port `RelayTunnelManager.swift` | Simplified from osaurus: API key auth (no secp256k1), WebSocket tunnel, request proxying, streaming detection, reconnect with backoff. | Unit: auth flow, frame encoding |
| 6.2 | Integration: relay → local server | End-to-end: remote request → relay → local server → response. | Integration: full relay path |

### Phase 7: Menu Bar App

**Goal:** Minimal SwiftUI control surface.

| # | Task | Details | Tests |
|---|------|---------|-------|
| 7.1 | Implement `MenuBarApp.swift` | Status item (green/red dot for running/stopped), start/stop toggle. | UI: menu bar interaction |
| 7.2 | Implement onboarding | First-launch flow: welcome → model directory selection (default `~/LMStudio/models` or `~/MLXModels` or custom) → provider key setup (optional) → complete. Persist choice. | UI: onboarding flow |
| 7.3 | Implement `SettingsView` | Popover: port, models dir (with file picker), provider keys, MCP toggle, relay toggle. | UI: settings changes |

### Phase 8: Tests & Hardening

**Goal:** Comprehensive test coverage per Definition of Done.

| # | Task | Details |
|---|------|---------|
| 8.1 | Unit tests — ModelDiscovery | Mock directories, edge cases (empty, nested, missing files) |
| 8.2 | Unit tests — DTOs | Encode/decode all request/response types |
| 8.3 | Unit tests — Router | Path normalization, route matching, method dispatch |
| 8.4 | Unit tests — Auth | Token validation, loopback trust, public paths |
| 8.5 | Unit tests — CORS | Origin reflection, preflight, sanitization |
| 8.6 | Unit tests — SSEStream | Frame formatting, streaming chunks |
| 8.7 | Unit tests — KVCacheStore | Cache operations, eviction, budget computation |
| 8.8 | Unit tests — ProviderKeychain | Store/retrieve/delete |
| 8.9 | Integration tests — Server | Start, bind, request/response cycle (mock inference) |
| 8.10 | Integration tests — OpenAI format | Full `/v1/chat/completions` round-trip (non-stream + stream) |
| 8.11 | Integration tests — Anthropic format | Full `/v1/messages` round-trip (non-stream + stream) |
| 8.12 | Integration tests — Model listing | `/v1/models` returns local + remote models |
| 8.13 | Integration tests — Provider proxy | Request → provider routing → mock HTTP → response |
| 8.14 | Integration tests — MCP | MCP client → server → tool call → response |
| 8.15 | Integration tests — Relay | Full relay path (if relay feature included) |
| 8.16 | UI tests — Onboarding | First-launch flow, directory selection, persistence |
| 8.17 | UI tests — Menu bar | Start/stop, status display |

---

## MVP Definition

The minimum viable product covers Phases 1–2 with basic model serving:

- [x] Repository scaffold
- [ ] Swift package with dependencies compiling
- [ ] Model discovery scanning `~/MLXModels` (or custom dir)
- [ ] `/v1/models` endpoint returning local models
- [ ] `/v1/chat/completions` endpoint serving local models (non-streaming)
- [ ] `/v1/chat/completions` endpoint serving local models (streaming)
- [ ] `/v1/messages` endpoint (Anthropic format → local models)
- [ ] CLI: `llmserverplus serve --port --models-dir`
- [ ] Basic config persistence (`~/.llmserverplus/config.json`)
- [ ] Onboarding with model directory selection
- [ ] All MVP tests passing

Post-MVP (Phase 3+): remote providers, MCP, relay, menu bar polish.

---

## Decisions Log

| Date | Decision | Rationale |
|------|----------|-----------|
| 2026-03-25 | Separate repo from osaurus | Clean architecture, different scope, different deps |
| 2026-03-25 | Support Anthropic-compatible API format broadly | Anthropic Messages compatibility is supported for local models and third-party providers that implement the format; avoid direct Anthropic/Claude proxying due to Anthropic licensing/usage terms |
| 2026-03-25 | OpenAI + Anthropic API formats, no Ollama | Replace Ollama entirely; two formats suffice |
| 2026-03-25 | Remote providers start with OpenAI + Gemini | Anthropic-format provider support remains allowed where the upstream provider is not Anthropic itself |
| 2026-03-25 | Model dir defaults to `~/MLXModels` | Matches Osaurus pattern; LM Studio dir selectable in onboarding |
| 2026-03-25 | MIT license | Permissive, matches Osaurus |
| 2026-03-26 | Defer Phase 6 relay when Tailscale already satisfies remote access | Tailscale removes the immediate need for a custom relay layer; keep relay optional for future non-tailnet exposure |

---

## Notes

- **Vikunja MCP:** Tool exists at `~/bin/vikunja-mcp` but is not registered in the current MCP toolset. Kanban board creation deferred until MCP connection is configured.
- **Reference code:** All inference engine code (ModelRuntime, KVCacheStore, etc.) is adapted from osaurus at `/Volumes/EnvoyUltra/Programming/Swift/osaurus/Packages/OsaurusCore/`.
