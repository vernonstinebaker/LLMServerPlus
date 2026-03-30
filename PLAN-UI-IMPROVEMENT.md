# UI Improvement Plan

## Current State

The menubar app is functional but minimal. It provides:

- `StatusPanelView` (300px popover): server status dot, copyable URL, Start/Stop pill, Reload/Settings/Quit buttons
- `SettingsView` (780px window): 3-tab sidebar (Server / Providers / MCP) with form fields and CRUD for providers and MCP servers
- `MenuBarViewModel`: publishes `effectiveProviderState` and `effectiveMCPState` but neither is surfaced in any view
- `MenuBarController`: 2-second polling loop calling `refreshStatus` + `refreshDiagnostics`

No log viewer, no per-service health detail, no activity indicator, no auth token, no model browser, no diagnostics panel.

---

## Gaps

### Status Panel

| Gap | Detail |
|---|---|
| No provider/MCP health indicators | `effectiveProviderState` and `effectiveMCPState` are computed but never shown |
| No activity indicator on menu bar icon | No blinking dot when the server is active or handling requests |
| No error detail | When a provider or MCP server is unhealthy there is no error message shown |

### Settings — Server Tab

| Gap | Detail |
|---|---|
| No auth token field | `ServerConfig.authToken: String?` exists but has no UI |
| No "Open Config in Finder" button | No way to reveal `~/.llmserverplus/config.json` |
| No "Reset to Defaults" button | No way to wipe settings back to factory state |
| No "Start at Login" toggle | No `LaunchAtLogin` integration |
| No log level picker | Cannot change the server log level from the UI |

### Settings — Providers Tab

| Gap | Detail |
|---|---|
| No provider type selector | `addProvider()` always creates `.custom`; no OpenAI/Gemini/Anthropic presets |
| No per-provider health badge | Provider cards show no live health status |

### Settings — MCP Tab

| Gap | Detail |
|---|---|
| No per-server health status | Cards show no connected/disconnected state |
| No MCP tools viewer | No way to see the tool list an MCP server exposes |
| No per-server error message | When `connected == false` there is no error reason shown |

### Missing Tabs / Windows

| Gap | Detail |
|---|---|
| No Diagnostics tab | No view of `RuntimeDiagnostics`, endpoint reachability, or per-service breakdown |
| No Logs tab | No in-app request log or server log viewer |
| No Models tab | No browser for local MLX models discovered in the models directory |

### Infrastructure

| Gap | Detail |
|---|---|
| `MenuBarActionPerforming` has no `showLogs` action | `WindowManager` would need a logs window type |
| No `LogEntry` model | Needed before building a log viewer |
| No log-level persistence | `ServerConfig` has no `logLevel` field |

---

## Implementation Plan

Each step is independently buildable, testable, and mergeable. Steps are ordered so that later steps can build on earlier ones.

---

### Step 1 — Surface Provider and MCP Health in the Status Panel

**Why first:** The data is already computed in `MenuBarViewModel`; this is a zero-backend-change win.

**Changes:**
- Add a `ServiceRow` view to `MenuBarViews.swift` — a compact HStack with a color-coded dot, label, and state badge (Healthy / Issue / Not Configured / Checking)
- Add a diagnostics section to `StatusPanelView` between the header and action bar, showing two `ServiceRow` items: Providers and MCP
- Only show the section when at least one of `effectiveProviderState` / `effectiveMCPState` is not `.unavailable`
- Widen the panel from 300px to 320px to accommodate the rows comfortably

**Tests:**
- Unit: `ServiceIndicatorState.label` for all cases (already exists — verify coverage)
- Snapshot / View preview: panel in running+healthy, running+unhealthy, stopped states

---

### Step 2 — Per-Provider and Per-MCP-Server Health Cards

**Why second:** Requires a richer diagnostics data model before the UI can show per-item state.

**Changes:**
- Add `ProviderDiagnostic` and `MCPServerDiagnostic` structs to `MenuBarViewModel` (or a new `DiagnosticsModels.swift`):
  ```swift
  struct ProviderDiagnostic: Equatable, Sendable {
      let name: String
      let state: ServiceIndicatorState
  }
  struct MCPServerDiagnostic: Equatable, Sendable {
      let name: String
      let connected: Bool
      let errorMessage: String?
  }
  ```
- Extend `RuntimeDiagnostics` with `providerDetails: [ProviderDiagnostic]` and `mcpDetails: [MCPServerDiagnostic]`
- Update `loadProviderState` and `loadMCPState` to populate these arrays (the MCP status endpoint already returns per-server `connected` and can be extended to carry an error string)
- Update `MenuBarViewModel` to publish `@Published var providerDiagnostics: [ProviderDiagnostic]` and `@Published var mcpDiagnostics: [MCPServerDiagnostic]`
- In `SettingsView.providersContent`, add a live health dot to each `ProviderCard`
- In `SettingsView.mcpContent`, add a connected/disconnected badge and optional error message to each MCP server card

**Tests:**
- Unit: `loadMCPState` with a mock response that has one connected and one disconnected server produces correct `MCPServerDiagnostic` array
- Unit: `effectiveProviderState` / `effectiveMCPState` logic unchanged

---

### Step 3 — Auth Token Field in Server Settings

**Why third:** Purely additive — no model changes needed, `ServerConfig.authToken` already exists.

**Changes:**
- Add `@Published public var editableAuthToken: String` to `MenuBarViewModel`, initialized from `config.authToken ?? ""`
- Update `saveSettings()` to write `authToken` (empty string → `nil`)
- Add a `SettingsField` / `StyledSecureSettingsTextField` for "Auth Token" under the Network subsection in `SettingsView.serverContent`
- Add hint: "When set, all requests must include `Authorization: Bearer <token>`"

**Tests:**
- Unit: `saveSettings()` with non-empty token stores it; empty string stores `nil`
- Unit: round-trip encode/decode of `ServerConfig` with `authToken` present and absent

---

### Step 4 — Log Level Picker

**Why fourth:** Requires a small model change (add `logLevel` to `ServerConfig`) that all later steps depend on.

**Changes:**
- Add `enum LogLevel: String, Codable, CaseIterable` with cases `debug`, `info`, `warning`, `error` to `LLMServerModels`
- Add `var logLevel: LogLevel` to `ServerConfig` (default `.info`)
- Update `ServerConfig.with(...)` factory
- Add `@Published public var editableLogLevel: LogLevel` to `MenuBarViewModel`
- Update `saveSettings()` to write `logLevel`
- Add a `Picker` for log level to the Features subsection of `SettingsView.serverContent`
- Thread `logLevel` through `CLICommandRunner` so it is passed when launching the server process

**Tests:**
- Unit: `LogLevel` encode/decode round-trip
- Unit: `ServerConfig` with `logLevel` round-trip
- Unit: `saveSettings()` persists `editableLogLevel`

---

### Step 5 — Diagnostics Tab

**Why fifth:** Consolidates all the health data from Steps 1–2 into a dedicated read-only view; no new data sources required.

**Changes:**
- Add `case diagnostics = "Diagnostics"` to `SettingsTab`
  - Icon: `"stethoscope"`, description: "Live health status of all server components"
- Add `diagnosticsContent` to `SettingsView`:
  - Endpoint reachability row (URL + green/red dot)
  - Providers section: one row per `providerDiagnostics` entry with state badge
  - MCP section: one row per `mcpDiagnostics` entry with connected badge + error string
  - A "Refresh" button that calls `viewModel.refreshDiagnostics()`
- Remove the diagnostics section from `StatusPanelView` added in Step 1 OR keep a compact summary there and link to this tab

**Tests:**
- Unit: `SettingsTab.allCases` includes `.diagnostics`
- View test: diagnostics content renders without crash when arrays are empty

---

### Step 6 — Models Browser Tab

**Why sixth:** Read-only view; only needs `FileManager` access and the existing `modelsDirectory` config value.

**Changes:**
- Add `struct LocalModelInfo: Identifiable, Equatable` with `id: String`, `name: String`, `sizeBytes: Int64?`, `path: String`
- Add `@Published var discoveredModels: [LocalModelInfo] = []` to `MenuBarViewModel`
- Add `func scanModels()` to `MenuBarViewModel` that enumerates `config.modelsDirectory` looking for directories containing a `config.json` (MLX model layout), populates `discoveredModels`
- Call `scanModels()` on init and when `modelsDirectory` changes (after `saveSettings`)
- Add `case models = "Models"` to `SettingsTab`
  - Icon: `"cpu"`, description: "Local MLX models available for inference"
- Add `modelsContent` to `SettingsView`:
  - List of model cards showing name, inferred size, and path
  - "Open in Finder" button per card
  - Empty state when directory is empty or missing

**Tests:**
- Unit: `scanModels()` with a mock directory structure returns correct `LocalModelInfo` array
- Unit: empty directory returns empty array; non-existent directory returns empty array

---

### Step 7 — Logs Tab (Request Log Viewer)

**Why seventh:** Requires infrastructure (log model, log store, server-side emission) before the view makes sense.

#### 7a — Log Data Model and In-Memory Store

**Changes:**
- Add to `LLMServerModels`:
  ```swift
  struct RequestLogEntry: Identifiable, Codable, Sendable {
      let id: UUID
      let timestamp: Date
      let method: String
      let path: String
      let statusCode: Int
      let durationMs: Double
      let modelID: String?
      let inputTokens: Int?
      let outputTokens: Int?
  }
  ```
- Add `actor RequestLogStore` to `ServerCore`:
  - Holds a capped circular buffer of the last 500 entries
  - `func append(_ entry: RequestLogEntry)`
  - `func entries() -> [RequestLogEntry]`
  - `func clear()`
- Add a middleware/hook in `ServerCore`'s request pipeline to append a `RequestLogEntry` after each response is sent

**Tests:**
- Unit: `RequestLogStore` respects the 500-entry cap (oldest entry is dropped)
- Unit: `RequestLogEntry` Codable round-trip

#### 7b — Log Viewer View

**Changes:**
- Add `@Published var requestLog: [RequestLogEntry] = []` to `MenuBarViewModel`
- Add `func fetchLog()` that calls a new `/v1/log` endpoint (or reads a shared log file) and populates `requestLog`
- Add `case logs = "Logs"` to `SettingsTab`
  - Icon: `"list.bullet.rectangle"`, description: "Recent API request activity"
- Add `logsContent` to `SettingsView`:
  - Stats bar: total requests, success rate, average duration
  - Filter pill row: All / Chat / Models / MCP
  - Scrollable list of log rows (timestamp, method badge, path, status code, duration)
  - Expandable row showing model ID + token counts when present
  - "Clear" button
  - "Export…" button that writes a JSON file via `NSSavePanel`

**Tests:**
- Unit: stats computation (success rate, avg duration) from a known log array
- Unit: filter logic for each pill

---

### Step 8 — "Open Config in Finder" and "Reset to Defaults"

**Why eighth:** Small quality-of-life additions; placed last because they are low-risk and non-blocking.

**Changes:**
- In the Server tab, below the Save button, add two secondary buttons in an HStack:
  - "Open Config in Finder" — calls `NSWorkspace.shared.selectFile(_:inFileViewerRootedAtPath:)` with the config file path from `FileAppStateStore`
  - "Reset to Defaults" — shows a `confirmationDialog`, then calls a new `viewModel.resetToDefaults()` method that saves a fresh `ServerConfig()` and resets all editable fields
- Expose `configFilePath: String` from `AppStateStore` protocol (already a file path on `FileAppStateStore`)

**Tests:**
- Unit: `resetToDefaults()` produces a `ServerConfig` equal to `ServerConfig()` after save
- Unit: `configFilePath` returns the expected `~/.llmserverplus/config.json` expansion

---

## Design Constraints

- All new views use existing design system components from `MenuBarViews.swift` (`SettingsSection`, `SettingsSubsection`, `SettingsField`, `SettingsToggle`, `GlassSurface`, etc.)
- No new third-party dependencies
- All new state in `MenuBarViewModel` is injected via init or testable via the existing `diagnosticsProvider` closure pattern
- `SettingsView` stays in a single file per tab section (no tab-per-file split) unless it exceeds ~600 lines
- `swift build` must pass with zero errors after each step; `swift test` must pass after each step

---

## Summary Table

| Step | Files Changed | New Files | Complexity |
|---|---|---|---|
| 1 — Health rows in status panel | `StatusPanelView.swift`, `MenuBarViews.swift` | — | Low |
| 2 — Per-item health cards | `MenuBarViewModel.swift`, `SettingsView.swift` | `DiagnosticsModels.swift` | Medium |
| 3 — Auth token field | `MenuBarViewModel.swift`, `SettingsView.swift` | — | Low |
| 4 — Log level picker | `ServerConfig.swift`, `MenuBarViewModel.swift`, `SettingsView.swift`, `CLICommandRunner.swift` | `LogLevel.swift` | Low |
| 5 — Diagnostics tab | `SettingsView.swift` | — | Low |
| 6 — Models browser tab | `MenuBarViewModel.swift`, `SettingsView.swift` | `LocalModelInfo.swift` | Medium |
| 7a — Log store | `ServerCore` request pipeline | `RequestLogEntry.swift`, `RequestLogStore.swift` | Medium |
| 7b — Logs tab | `MenuBarViewModel.swift`, `SettingsView.swift` | — | Medium |
| 8 — Config helpers | `MenuBarViewModel.swift`, `SettingsView.swift`, `AppStateStore.swift` | — | Low |
