**Final Implementation Specification: MCP Server Proxy Mode + Server-Side Agentic Loop**

**Project**: llmserverplus
**Goal**: Enable local and remote tools (MCP) to be utilized by standard API clients (OpenCat) via a server-side loop, and provide a unified MCP proxy for native MCP clients.

### Core Architecture & Philosophy
- **Unified Host**: The main `llmserverplus` process hosts both the OpenAI API and the MCP proxy.
- **Dual Capabilities**:
  1. **[IMPLEMENTED]** A full MCP Server Proxy (`/mcp/messages`) acting as an Aggregator for local tools (Vikunja, WebDAV, etc.).
  2. **[DONE]** A Server-Side Agentic Loop on the `/v1/chat/completions` endpoint for "dumb" clients like OpenCat.
- **Opt-In Safety**: All features toggleable via config. Strict token circuit-breakers to prevent OOM.

---

### Execution Roadmap

#### Phase 1: Foundation & Proxy Aggregator (Completed ✅)
- **Status:** **DONE**. In our previous sessions, we successfully implemented `MCPServiceManager` as the MCPAggregator. It connects to sub-servers, prefixes their tool names to prevent collisions, natively exposes them over HTTP/SSE via `/mcp/messages` using `StatelessHTTPServerTransport`, and integrates cleanly with the daemon lifecycle.

#### Phase 2: Stdio CLI Bridge (Bridge for Claude Desktop)
- Native MCP clients like Claude Desktop only connect via standard I/O (stdio). They cannot connect directly to our HTTP/SSE endpoints via their config files.
- **Goal:** Implement a lightweight `llmserverplus mcp-bridge` CLI command. When run, it takes `stdin` and forwards it via HTTP POST to our local daemon's `/mcp/messages` endpoint, and pipes the daemon's responses back out to `stdout`. This allows Claude Desktop to use `llmserverplus` as its sole unified toolbox.
- **Status:** **DONE** (`Sources/LLMServerCLI/MCPBridgeCommand.swift`, commit `11d1f4ee`).

#### Phase 3: Server-Side Agentic Loop (Making OpenCat Work)
- **The Problem:** OpenCat speaks standard OpenAI `/v1/chat/completions`. It understands text, not MCP. To let OpenCat use tools like `vikunja`, the server must handle the back-and-forth reasoning loop internally.
- **Step 3.1 – MCP Activation & Auto-Execute Config**
  - Add `mcp.autoExecute` boolean to `ServerConfig`.
- **Step 3.2 – ToolExecutionLoop & Circuit Breaker**
  - Create the `ToolExecutionLoop` to intercept chat completion requests. It injects the tool schemas from `MCPAggregator` into the LLM context, evaluates the model, executes tools when requested, and loops back injecting the tool results until a final text response is produced.
  - Implement a token circuit breaker (`maxTokensPerLoop`) to forcefully exit and prevent MLX OOM crashes.
- **Step 3.3 – In-Stream Tracing (Crucial UX)**
  - For streaming requests (which OpenCat uses), `llmserverplus` must stream standard Markdown tokens back to OpenCat *while* it's thinking and executing tools.
  - Example output streamed to OpenCat:
    `> 🛠️ **Calling Tool:** vikunja_create_task...`
    `> ✅ **Success**`
    `(Final LLM response text)`
- **Status:** **DONE** (`Sources/ServerCore/ToolExecutionLoop.swift`, commit `11d1f4ee`).

#### Phase 4: Observability & Release
- Add structured logging for agentic reasoning steps in the menubar app.
- Documentation updates for connecting OpenCat and Claude Desktop.
- **Status:** **DONE** (`Sources/ServerCore/ToolExecutionLoop.swift`, `Sources/ServerCore/OpenAIHandler.swift`, `Sources/ServerCore/RequestHandler.swift`, `Sources/LLMServerModels/RequestLogEntry.swift`, `Sources/LLMServerUI/InsightsViews.swift`). Tool calls are recorded in the request log and surfaced as badges in the Insights view.

---

### Implementation Directives

Proceed with Phase 2 & Phase 3 as follows:
1. Implement the `mcp-bridge` CLI command for stdio testing.
2. Build the `ToolExecutionLoop` logic into the inference pipeline, overriding strict non-agent constraints specifically for this opt-in flow.