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
- Anthropic-compatible endpoint: `POST /v1/messages` (local models only — see note below)
- Model listing: `GET /v1/models`
- Remote proxy to **OpenAI** and **Gemini** via API keys
- MCP stdio server for integration with Claude Desktop, Cursor, and other MCP clients
- WebSocket relay for internet exposure
- Minimal macOS menu bar app

## A Note on Anthropic

LLMServerPlus exposes a `/v1/messages` endpoint that accepts requests in Anthropic's Messages API format. This endpoint exists to let clients that speak the Anthropic format (such as Claude Code pointed at a local server) use locally-running models.

Due to Anthropic's licensing terms, LLMServerPlus does **not** proxy requests to Anthropic's API. The Anthropic-compatible endpoint routes exclusively to locally-served models. For remote provider proxying, LLMServerPlus supports OpenAI and Gemini.

## Requirements

- macOS 15 or later
- Apple Silicon (M1 or later)
- MLX-compatible models downloaded to `~/MLXModels`

## Installation

TBD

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

## Configuration

TBD

## License

[MIT](LICENSE.md)
