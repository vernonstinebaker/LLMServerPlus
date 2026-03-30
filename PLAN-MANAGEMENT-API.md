# Management API Plan

## Goal

Make the HTTP server the single source of truth for all state. The UI, CLI, agents, and future clients query and mutate the backend exclusively via HTTP — no direct file reads/writes for status, models, config, providers, or MCP servers from any client.

## Full Endpoint Surface

```
GET    /health                              existing
POST   /v1/shutdown                         new — replaces SIGTERM via PID file
POST   /v1/reload                           new — replaces SIGHUP via PID file

GET    /v1/settings                         new
PUT    /v1/settings                         new — full replace
PATCH  /v1/settings                         new — partial update

GET    /v1/providers                        new
POST   /v1/providers                        new — upsert by name
DELETE /v1/providers/:name                  new
GET    /v1/providers/health                 new — all providers reachability
GET    /v1/providers/:name/health           new — single provider reachability

GET    /v1/models                           existing — OpenAI format
GET    /v1/models/health                    new — models dir accessible + count

GET    /v1/mcp/servers                      new
POST   /v1/mcp/servers                      new — upsert by name
DELETE /v1/mcp/servers/:name                new
GET    /v1/mcp/health                       existing at /mcp/health — also at /v1/mcp/health
GET    /v1/mcp/servers/:name/health         new — single MCP server health

GET    /v1/log                              existing at /log — also at /v1/log
```

Note: The existing `/v1/*` prefix normalization in `Router.normalize` strips `/v1` before routing.
New management routes must be added **before** normalization with a separate raw-path check, or the
normalize logic must be updated to NOT strip `/v1` from management paths.

**Chosen approach**: add a new pre-normalization routing pass for management paths that start with
`/v1/shutdown`, `/v1/reload`, `/v1/settings`, `/v1/providers`, `/v1/models/health`, `/v1/mcp/servers`,
`/v1/mcp/health`. The router checks the raw URI for these before calling `normalize`.

## Architecture

### Config Mutation Callback

`RequestHandler` currently holds an immutable `config: ServerConfig` snapshot. For write endpoints
that mutate config (PUT/PATCH settings, upsert/delete providers and MCP servers), the handler needs
to:
1. Apply the mutation to the live config
2. Save to disk
3. Signal `LLMServer.applyReload(...)` so new connections pick up the updated config

`LLMServer` already has `applyReload(config:mcpService:modelService:)`. We add a `configMutator`
closure to `RequestHandler`:

```swift
let configMutator: (@Sendable (ServerConfig) async throws -> ServerConfig)?
```

`LLMServer` provides a concrete implementation: it updates its own `config`, saves to disk, and
returns the new config. The handler calls this closure and returns 200 with the resulting config.

### Handler Files

| File | Endpoints |
|---|---|
| `LifecycleHandler.swift` | POST /v1/shutdown, POST /v1/reload |
| `SettingsHandler.swift` | GET/PUT/PATCH /v1/settings |
| `ProvidersHandler.swift` | GET/POST/DELETE /v1/providers, GET /v1/providers/health, GET /v1/providers/:name/health |
| `ModelsHealthHandler.swift` | GET /v1/models/health |
| `MCPServersHandler.swift` | GET/POST/DELETE /v1/mcp/servers, GET /v1/mcp/servers/:name/health |

### Router Changes

New `Route` enum cases:
```swift
case v1Shutdown
case v1Reload
case v1SettingsGet
case v1SettingsPut
case v1SettingsPatch
case v1ProvidersGet
case v1ProvidersUpsert
case v1ProvidersDelete(name: String)
case v1ProvidersHealth
case v1ProviderHealth(name: String)
case v1ModelsHealth
case v1MCPServersGet
case v1MCPServersUpsert
case v1MCPServersDelete(name: String)
case v1MCPHealthGet
case v1MCPServerHealth(name: String)
```

`route(method:path:)` takes the **raw** path (pre-normalization) for management routes and the
normalized path for inference routes. The switch statement in `RequestHandler` calls
`Router.route(method: head.method, rawPath: head.uri)` — a new overload that handles both.

Alternatively (simpler): add management routes to the existing `route(method:path:)` but match them
on the **normalized** path. Since `normalize` strips `/v1`, `/v1/settings` → `/settings`,
`/v1/providers` → `/providers`, etc. These don't conflict with any existing routes.

**Chosen approach (simpler)**: use normalize as-is. After normalization:
- `/v1/shutdown` → `/shutdown`
- `/v1/settings` → `/settings`
- `/v1/providers` → `/providers`
- `/v1/providers/openai` → `/providers/openai`
- `/v1/models/health` → `/models/health`  ← careful: `/v1/models` → `/models` (existing), `/v1/models/health` → `/models/health` (new)
- `/v1/mcp/servers` → `/mcp/servers`
- `/v1/mcp/health` → `/mcp/health` (already exists)

This is clean. The router already handles `/models` separately from `/models/health`.

### Shutdown and Reload

`POST /v1/shutdown`: the handler calls a `@Sendable () async -> Void` closure injected into
`RequestHandler`. `LLMServer` provides the closure which calls `LLMServer.stop()` then
`exit(0)`. Response is sent before calling the closure (fire-and-forget with a short delay).

`POST /v1/reload`: the handler calls the `configMutator` with the identity transform (re-reads
config from disk) or simply calls a `reloadClosure`. In practice: re-read config from disk,
call `applyReload`. Used when someone edits the file externally and wants the server to pick it up.

## Request/Response Schemas

### GET /v1/settings → 200
```json
{
  "port": 5801,
  "modelsDirectory": "~/MLXModels",
  "authToken": null,
  "allowedOrigins": ["*"],
  "trustLoopback": true,
  "listenHost": "127.0.0.1",
  "mcpEnabled": false,
  "relayEnabled": false,
  "logLevel": "info"
}
```
Note: `mcpServers` and `providers` are NOT included here (they have dedicated endpoints).

### PUT /v1/settings — body: same shape as GET response → 200 with updated settings
### PATCH /v1/settings — body: any subset of fields → 200 with updated settings

### GET /v1/providers → 200
```json
[
  { "name": "openai", "baseURL": "https://api.openai.com", "apiKey": null, "apiKeyEnvironmentVariable": "OPENAI_API_KEY", "enabled": true }
]
```

### POST /v1/providers — body: RemoteProviderConfig (upsert by name) → 200 with the provider
### DELETE /v1/providers/:name → 204 No Content

### GET /v1/providers/health → 200
```json
{ "providers": [{ "name": "openai", "reachable": true, "latencyMs": 42 }] }
```

### GET /v1/providers/:name/health → 200 single provider health

### GET /v1/models/health → 200
```json
{ "accessible": true, "directory": "/Users/user/MLXModels", "modelCount": 3 }
```

### GET /v1/mcp/servers → 200 — list of MCPServerConfig
### POST /v1/mcp/servers — body: MCPServerConfig (upsert by name) → 200
### DELETE /v1/mcp/servers/:name → 204 No Content
### GET /v1/mcp/servers/:name/health → 200 — connection status for one server

### POST /v1/shutdown → 200 `{"status":"shutting_down"}`
### POST /v1/reload → 200 `{"status":"reloaded"}`

## Implementation Order

1. **LifecycleHandler** — simplest, no config mutation, just callbacks
2. **SettingsHandler** — read + write settings (excl. providers/mcp)
3. **ProvidersHandler** — CRUD + health
4. **ModelsHealthHandler** — read-only filesystem check
5. **MCPServersHandler** — CRUD + health via MCPService

Each step: write tests → implement → `swift build` → `swift test` → commit.

## UI Update (after all endpoints done)

- `MenuBarViewModel.refreshStatus()`: replace PID file check with `GET /health`
- `MenuBarViewModel.scanModels()`: replace inline FS scan with `GET /v1/models`
- `MenuBarViewModel.loadRuntimeDiagnostics()`: use `GET /v1/providers/health`, `GET /v1/mcp/health`
- `MenuBarViewModel.addProvider()` / `removeProvider()`: call `POST`/`DELETE /v1/providers`
- `MenuBarViewModel.addMCPServer()` / `removeMCPServer()`: call `POST`/`DELETE /v1/mcp/servers`
- `MenuBarViewModel.saveSettings()`: call `PUT /v1/settings`
- `CLICommandRunner.stop()`: call `POST /v1/shutdown` (with fallback to SIGTERM if server unreachable)
- `CLICommandRunner.reload()`: call `POST /v1/reload`
- Remove `FileAppStateStore` reads from `MenuBarViewModel` — bootstrap from `GET /v1/settings` instead
