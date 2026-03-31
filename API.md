# LLMServerPlus API Reference

## CLI

```
llmserverplus <command> [options]
```

### Commands

| Command | Description |
|---|---|
| `serve` | Start the server |
| `list` | List available local models |
| `stress` | Run sequential inference stress checks |
| `providers` | List configured remote providers |
| `provider add <name> <url> <key>` | Add a remote provider |
| `provider remove <name>` | Remove a remote provider |
| `provider test <name>` | Test a provider connection |
| `mcp servers` | List configured MCP servers |
| `mcp add-stdio <name> <command> [--arg <a>]... [--env K=V]...` | Add a stdio MCP server |
| `mcp add-http <name> <url> [--header K:V]...` | Add a streamable HTTP MCP server |
| `mcp remove <name>` | Remove a configured MCP server |
| `status` | Check server status |
| `stop` | Stop the running server |
| `reload` | Reload config in the running server |
| `help` | Show help |

### `serve` options

| Flag | Default | Description |
|---|---|---|
| `--port <port>` | `5801` | Server port |
| `--models-dir <path>` | `~/MLXModels` | Local models directory |
| `--expose` | off | Allow LAN connections (bind `0.0.0.0`) |

### Environment variables

| Variable | Description |
|---|---|
| `LLMSERVERPLUS_CONFIG_DIR` | Override config directory (default: `~/.llmserverplus`) |
| `LLMSERVERPLUS_CONFIG_PATH` | Override full config file path |

Config file: `~/.llmserverplus/config.json`
Log file: `~/.llmserverplus/server.log`

### Multiple instances

Each `serve` process binds its own port and is fully independent. To isolate configs use `LLMSERVERPLUS_CONFIG_DIR`:

```bash
llmserverplus serve --port 5801 --models-dir /Volumes/models --expose &
LLMSERVERPLUS_CONFIG_DIR=/tmp/llmtest llmserverplus serve --port 5802 &
```

`status` and `stop` target the port in the loaded config. To target a specific instance directly:

```bash
curl -X POST http://127.0.0.1:5802/v1/shutdown
```

---

## HTTP API

All paths are prefix-normalised before routing. The following prefixes are stripped:

- `/v1beta` → `/`
- `/v1/api` → `/`
- `/api` → `/`
- `/v1` → `/`

Examples: `GET /v1/models` and `GET /models` resolve to the same handler.

### Health

| Method | Path | Description |
|---|---|---|
| `GET` | `/health` or `/` | `{"status":"healthy","name":"llmserverplus"}` |
| `HEAD` | `/health` or `/` | 200 OK |

### Models

| Method | Path | Description |
|---|---|---|
| `GET` | `/v1/models` | All models (local + remote), OpenAI format |
| `GET` | `/v1/models/local` | Local MLX models only |
| `GET` | `/v1/models/remote` | Remote provider models only |
| `GET` | `/v1/models/health` | Health of all model sources |
| `GET` | `/v1/models/local/health` | Health of local model source |
| `GET` | `/v1/models/remote/health` | Health of remote model sources |

### Inference

| Method | Path | Description |
|---|---|---|
| `POST` | `/v1/chat/completions` | OpenAI-compatible chat completions |
| `POST` | `/v1/messages` | Anthropic-compatible messages |
| `POST` | `/v1beta/models/<model>:generateContent` | Gemini generateContent |
| `POST` | `/v1beta/models/<model>:streamGenerateContent` | Gemini streaming |

**Model routing:**

- Local model: pass the model name directly (e.g. `mlx-community/Qwen3.5-9B-MLX-4bit`)
- Remote model: use `provider/model` format (e.g. `openai/gpt-4o`, `gemini/gemini-2.0-flash`)

### Providers

| Method | Path | Description |
|---|---|---|
| `GET` | `/v1/providers` | List configured providers |
| `POST` | `/v1/providers` | Add or update a provider |
| `DELETE` | `/v1/providers/<name>` | Remove a provider |
| `GET` | `/v1/providers/health` | Health of all providers |
| `GET` | `/v1/providers/<name>/health` | Health of a specific provider |

### Settings

| Method | Path | Description |
|---|---|---|
| `GET` | `/v1/settings` | Get current settings |
| `PUT` | `/v1/settings` | Replace settings |
| `PATCH` | `/v1/settings` | Partial update settings |

### MCP

| Method | Path | Description |
|---|---|---|
| `GET` | `/mcp/health` | MCP subsystem health |
| `GET` | `/mcp/status` | MCP subsystem status |
| `GET` | `/mcp/tools` | List all available MCP tools |
| `POST` | `/mcp/call` | Call an MCP tool |
| `GET` | `/v1/mcp/servers` | List configured MCP servers |
| `POST` | `/v1/mcp/servers` | Add or update an MCP server |
| `DELETE` | `/v1/mcp/servers/<name>` | Remove an MCP server |
| `GET` | `/v1/mcp/servers/<name>/health` | Health of a specific MCP server |

### Management

| Method | Path | Description |
|---|---|---|
| `POST` | `/v1/shutdown` | Gracefully shut down the server |
| `POST` | `/v1/reload` | Reload config (equivalent to SIGHUP) |
| `GET` | `/v1/log` | Tail the server log |
