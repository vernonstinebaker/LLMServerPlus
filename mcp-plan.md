# MCP Hub Completion Plan

## Purpose

This document is the authoritative working plan for completing the MCP Hub functionality across:

- `llmserverplus` (host-side MCP hub, proxy, routing, discovery, and remote access surface)
- `../llmservercontrol` (remote client app on iPhone/iPad for discovering and using MCP services exposed by the `llmserverplus` host)

Primary target outcome:

- A remote client such as `llmservercontrol` can connect to an `llmserverplus` host over the existing VPN/Tailscale network and use MCP-backed host tools safely and efficiently.
- Example: from an iPhone/iPad client, search reminders on the host through an MCP server such as iMCP, routed by `llmserverplus`.

This plan assumes transport security between devices is already provided externally by VPN/Tailscale. Native TLS and device pairing remain optional hardening work and are intentionally deferred to the end.

## Why The Previous Plan Was Replaced

The earlier `mcp-plan.md` was stale relative to the current codebase and current product goal.

It reflected a prior effort focused on:

- a partially different MCP proxy track
- a server-side agentic loop for standard LLM clients
- completed-state assumptions that no longer match the current remaining work

After auditing the current implementation in `llmserverplus` and `../llmservercontrol`, the main remaining work is different:

- complete and document the hub-facing MCP transport surface
- finish end-to-end remote MCP tool invocation through the hub
- add just-in-time tool discovery/filtering to reduce prompt bloat
- make `llmservercontrol` a practical remote MCP client for host services

This file replaces the old plan and should be treated as the single source of truth going forward.

## Non-Goals

- Do not replace the existing OpenAI/Anthropic/Gemini inference APIs.
- Do not rewrite the MCP layer in another language.
- Do not add server-side semantic memory or agent autonomy beyond MCP tool discovery/routing.
- Do not make TLS or pairing prerequisites for MVP remote MCP usage.

## Current Verified Baseline

The following are already implemented and should be treated as existing foundation, not re-planned from scratch:

- `llmserverplus` can connect to stdio MCP servers and remote streamable HTTP MCP servers.
- `llmserverplus` aggregates tools across configured MCP servers and prefixes tool names.
- `llmserverplus` exposes MCP admin endpoints including `/mcp/status`, `/mcp/tools`, `/mcp/call`, `/mcp/servers`, and `/mcp/servers/<name>/health`.
- `llmserverplus` contains a proxy transport path for `/mcp/messages` and `/mcp/sse`, with tests currently focused on `/mcp/messages`.
- `llmservercontrol` can manage MCP server configs, list tool metadata, and call tools through `/mcp/call`.
- Bearer-token auth already exists at the `llmserverplus` HTTP layer.

The major missing areas are:

- clear, documented, tested remote MCP client transport behavior for the hub surface
- end-to-end MCP proxy support beyond minimal initialize/list behavior
- just-in-time tool discovery/filtering to avoid prompt bloat
- remote-client UX in `llmservercontrol` for browsing, filtering, and invoking host MCP services as a first-class capability

## Delivery Rules

These rules apply to every phase below.

### TDD Rule

For each increment:

1. Add or extend tests first.
2. Confirm the new/changed tests fail for the expected reason.
3. Implement the smallest change that makes them pass.
4. Run the full required verification suite for that phase.
5. Update this document to reflect actual status before concluding the phase.

### Definition of Done Per Phase

Each phase is complete only when all of the following are true:

1. Targeted new tests exist and pass.
2. Full repo quality gates for touched code pass.
3. Docs for any user-visible API or workflow changes are updated.
4. This plan file is updated:
   - mark completed steps
   - record deviations from plan
   - record follow-up items discovered during implementation
   - record actual commit SHA once committed
5. A git commit is created for the completed phase.
6. That commit is pushed after tests and quality gates pass.

### Required Verification Commands

For `llmserverplus` phases touching production code:

```bash
swift build
swift test
swiftlint --strict
swiftformat --lint .
periphery scan
```

For `llmservercontrol` phases, use its canonical verification path:

```bash
Scripts/verify.sh
```

If a phase only touches one repo, still run that repo's full quality gates before commit/push.

## Phase Status Ledger

Update this section at the end of every phase.

| Phase | Status | Date | Commit | Pushed | Notes |
|---|---|---|---|---|---|
| 0 | Complete | 2026-05-11 | 35004c0e4f449c78c67d80ff38a39df809c760e8 | yes | `/mcp/messages` documented as MVP hub transport, `/mcp/sse` explicitly documented as unsupported |
| 1 | Complete | 2026-05-11 | f3aba4e0b82b491c6647f8a5738d6e7ae596ce2a | yes | Rich `tools/call` payloads preserved, stdio-backed proxy calls covered, tool-call timeouts bounded |
| 2 | Complete | 2026-05-11 | 4cd0684f40588f31f343f8e47da3dfe0208cf7bd | yes | Stable prefixed tool identities documented, stale tools removed on refresh/config churn, degraded servers no longer poison healthy tool calls |
| 3 | Complete | 2026-05-11 | e9eb2e89fb3f22f9e6e04b4a6ceca0c93a91c4ec | yes | Added lexical `GET /mcp/tools/search` discovery with server filter, limit clamping, and stable top-result coverage over 200+ synthetic tools |
| 4 | Complete | 2026-05-12 | ffa2162f0cbd7fc1a7cf1b4f1e7403430b3b8c2c | yes | Remote MCP search, detail, invocation UI, live fixture-backed integration/UI coverage, and stable `Scripts/verify.sh` simulator preboot |
| 5 | Complete | 2026-05-12 | d9aae83d3513db50e4f68857b6e2636458dbe6e1 | yes | Host inference history split, app-bundled stdio MCP prelaunch, full host quality gates, and cross-repo workflow docs completed; companion `llmservercontrol` docs commit: `249beca163407d870d77a52b09f8192b61a3813a` |
| 6 | Optional / Not Started | - | - | - | TLS, pairing, and extra hardening |

## Phase 0: Freeze the Contract and the Baseline

### Goal

Before changing behavior, make the intended hub contract explicit so future agents do not have to reverse-engineer expected behavior from partial code and tests.

### Deliverables

- A documented MCP hub transport/API contract in `API.md`.
- A short architecture section in `README.md` explaining host vs remote-client roles.
- New tests that codify currently intended MCP proxy behavior before feature expansion.

### TDD Steps

1. Add route-level and integration tests in `llmserverplus` that capture the intended external MCP hub surface:
   - `/mcp/messages` initialize behavior
   - `/mcp/messages` tools/list behavior
   - `/mcp/messages` tools/call behavior placeholder test if not yet implemented through proxy
   - `/mcp/sse` expected behavior test or explicit unsupported test if SSE remains deferred
   - auth behavior for MCP proxy endpoints
2. Make failing expectations explicit where the current implementation is incomplete.
3. Only after tests exist, update docs to match the chosen contract.

### Implementation Tasks

1. Decide and document the near-term authoritative remote MCP client path:
   - Option A: `/mcp/messages` is the supported public path for MVP.
   - Option B: `/mcp/sse` and `/mcp/messages` are both supported for MVP.
2. Prefer the smallest path that matches current code reality.
3. Update `API.md` to include:
   - MCP remote client endpoints
   - expected request headers
   - auth requirements
   - supported methods and unsupported methods
   - known limitations for MVP
4. Update `README.md` with a short “MCP Hub” section:
   - host role of `llmserverplus`
   - remote client role of `llmservercontrol`
   - Tailscale/VPN deployment expectation

### Files Likely Touched

- `API.md`
- `README.md`
- `Sources/ServerCore/Router.swift`
- `Sources/ServerCore/RequestHandler.swift`
- `Tests/ServerCoreTests/RouterTests.swift`
- `Tests/IntegrationTests/MCPProxyIntegrationTests.swift`

### Exit Criteria

- The supported MCP remote client contract is documented.
- Proxy auth expectations are tested.
- SSE status is explicit: either supported and tested, or deferred and documented.

### Commit

- Suggested message: `docs: lock down mcp hub contract and baseline tests`

---

## Phase 1: Complete the Host-Side MCP Proxy Surface

### Goal

Make `llmserverplus` a reliable upstream MCP hub for remote clients, not just an internal aggregator with partial proxy coverage.

### Deliverables

- Fully working proxy request handling for the chosen MVP transport.
- End-to-end support for at least:
  - initialize
  - tools/list
  - tools/call
- Correct result routing back to the requesting remote client.
- Deterministic behavior under concurrent requests.

### TDD Steps

1. Add failing integration tests covering:
   - proxy `tools/call` success
   - proxy `tools/call` tool-not-found error mapping
   - proxy call against stdio-backed MCP server through hub surface
   - concurrent remote calls to different tools
   - concurrent remote calls to the same underlying server
   - remote call with bearer auth required
2. Add tests for response content integrity:
   - text content
   - structured content
   - `_meta`
   - image/resource payload pass-through when present
3. If SSE is part of MVP, add failing tests for:
   - initial connection handshake
   - event stream framing
   - cleanup on disconnect

### Implementation Tasks

1. Audit and tighten `MCPServiceManager.handleProxyRequest` so it reflects the declared contract.
2. Ensure `tools/call` is fully wired through proxy transport, not only via `/mcp/call` admin endpoint.
3. Ensure header normalization does not accidentally break SSE if SSE is supported.
4. Ensure errors are mapped consistently:
   - unknown tool
   - server unavailable
   - timeout
   - invalid params
5. Ensure the actor state remains safe for concurrent request handling.
6. Ensure hub shutdown properly tears down active proxy transport state and child MCP connections.

### Files Likely Touched

- `Sources/Inference/MCPService.swift`
- `Sources/ServerCore/MCPTransportAdapter.swift`
- `Sources/ServerCore/RequestHandler.swift`
- `Tests/IntegrationTests/MCPProxyIntegrationTests.swift`
- `Tests/InferenceTests/MCPServiceTests.swift`

### Exit Criteria

- Remote MCP clients can initialize, list tools, and call tools through the hub surface.
- Results are returned without corruption.
- Concurrency tests pass.
- Admin endpoints and proxy endpoints remain compatible.

### Commit

- Suggested message: `feat: complete host-side mcp proxy tool execution`

---

## Phase 2: Add Stable Tool Identity, Health, and Invocation Semantics

### Goal

Strengthen the hub's internal registry and external behavior so remote clients have stable expectations even as local MCP servers reconnect, fail, or are reconfigured.

### Deliverables

- Stable tool identity semantics for aggregated tools.
- Better health/error visibility for remote clients and `llmservercontrol`.
- Predictable behavior during server reconnects and timeouts.

### TDD Steps

1. Add failing tests for registry behavior:
   - prefixed names remain stable across reconnect
   - server reconnect does not duplicate tools
   - disabled server removes its tools from aggregate listing
   - reconnect preserves metadata when available
2. Add failing tests for operational behavior:
   - one bad server does not block unrelated tool calls
   - timed-out server surfaces clear error to proxy caller
   - aggregate list reflects partial degradation accurately
3. Add tests for per-server health and aggregate health JSON shape if changed.

### Implementation Tasks

1. Tighten internal registry refresh rules to avoid stale/duplicate tool state.
2. Decide whether tool identity is strictly `<prefix>_<name>` for MVP and document that as stable contract.
3. Improve health reporting if needed:
   - connection status
   - last error
   - tool count
   - optional last successful refresh timestamp if useful
4. Ensure `MCPServersHandler` and `/mcp/status` remain authoritative for diagnostics.
5. Preserve minimalism: avoid introducing a second registry abstraction unless tests force it.

### Files Likely Touched

- `Sources/Inference/MCPService.swift`
- `Sources/LLMServerModels/MCPModels.swift`
- `Sources/ServerCore/MCPHandler.swift`
- `Sources/ServerCore/MCPServersHandler.swift`
- `Tests/InferenceTests/MCPServiceTests.swift`
- `Tests/ServerCoreTests/MCPHandlerTests.swift`
- `Tests/ServerCoreTests/MCPServersHandlerTests.swift`

### Exit Criteria

- Aggregate tool state stays correct across reconnects and partial failures.
- Remote clients receive actionable errors.
- Health surfaces are suitable for remote UI display.

### Commit

- Suggested message: `refactor: stabilize mcp registry and health semantics`

---

## Phase 3: Add Just-in-Time Tool Discovery and Filtering

### Goal

Reduce prompt bloat by allowing remote clients and agentic workflows to request a small, relevant subset of tools instead of the full registry.

This is the main missing capability relative to the MCP Hub vision.

### MVP Scope

Start with lexical + metadata ranking before semantic embeddings.

Why:

- it is much smaller and easier to validate
- it will already improve remote-client usability
- it creates the API and ranking seams needed for later semantic upgrades

### Deliverables

- A new server-side discovery endpoint or query mode returning ranked relevant tools.
- Ranking based on query text against name/title/description/prefix/server metadata.
- Optional namespace or server filters.
- Small-result responses suitable for agent/tool-context reduction.

### TDD Steps

1. Add failing model/unit tests for ranking primitives:
   - exact name match beats description-only match
   - prefix/server-name match contributes score
   - read-only vs destructive hints can be surfaced but do not dominate relevance unless intended
   - empty query behavior is defined and tested
2. Add failing handler/integration tests for API behavior:
   - query returns top N tools sorted by relevance
   - query with `limit=5` returns 5 or fewer results
   - query can filter by server name or prefix
   - query over 200+ synthetic tools returns a stable top 5
3. Add one performance-oriented integration test with synthetic data to prevent pathological slowness.

### Implementation Tasks

1. Introduce a minimal ranking component in `llmserverplus`.
2. Prefer a small, explicit scorer first, for example:
   - exact tool name
   - token overlap with title/description
   - server name / tool prefix matches
   - optional metadata bonus for read-only tools when query looks informational
3. Add a public API surface for discovery, for example one of:
   - `GET /mcp/tools/search?q=...&limit=...`
   - or `POST /mcp/tools/search`
4. Return enough metadata for client-side display and direct invocation.
5. Keep the full `/mcp/tools` endpoint intact; discovery is additive.

### Optional Semantic Upgrade Within Phase 3

Only do this after lexical ranking lands and is stable.

1. Add a pluggable ranking protocol so lexical and semantic scoring can coexist.
2. Evaluate lightweight local embeddings only if lexical ranking proves insufficient.
3. Keep semantic indexing behind a feature flag until benchmarked.

### Files Likely Touched

- `Sources/LLMServerModels/MCPModels.swift`
- `Sources/Inference/` new ranking/search type(s)
- `Sources/ServerCore/MCPHandler.swift`
- `Sources/ServerCore/Router.swift`
- `API.md`
- `Tests/InferenceTests/` new ranking tests
- `Tests/IntegrationTests/` new MCP search tests

### Exit Criteria

- A remote client can ask for the most relevant tools for a query.
- Synthetic 200+ tool test passes and returns sensible top results.
- Full tool listing remains available for diagnostics/admin use.

### Commit

- Suggested message: `feat: add jit mcp tool discovery and ranking`

---

## Phase 4: Build the Remote MCP Client Experience in `llmservercontrol`

### Goal

Turn `llmservercontrol` from an MCP admin browser into a practical remote MCP client for host-side services.

This phase is specifically about the iPhone/iPad use case.

### Example User Story

- User opens `llmservercontrol` on iPhone.
- App connects to remote `llmserverplus` over Tailscale.
- User searches for `reminders`, sees relevant host tools exposed by iMCP.
- User invokes a selected tool and reads the result in a mobile-friendly UI.

### Deliverables

- Remote MCP discovery UI in `llmservercontrol`.
- Tool detail and invocation UI.
- Result rendering for common MCP content types.
- Clear distinction between:
  - configured MCP servers
  - all tools
  - relevant tools for a search/query

### TDD Steps

1. Add API client tests for new discovery endpoint/query mode.
2. Add app state tests for:
   - load ranked tools
   - invoke selected tool
   - error state propagation
3. Add UI tests for:
   - searching tools by intent text
   - viewing ranked results
   - opening a tool detail screen
   - invoking a tool with arguments
   - displaying tool output
4. Add E2E tests against the live harness for:
   - remote MCP search flow
   - remote MCP call flow

### Implementation Tasks

1. Extend `APIClient` to support the new discovery endpoint.
2. Extend `AppState` to load and cache:
   - full MCP server list
   - full MCP tools list when needed
   - ranked query results separately
3. Evolve `MCPView` from admin-centric browsing into dual-mode UX:
   - browse mode
   - search-by-task mode
4. Add a tool detail sheet/screen:
   - name
   - title/description
   - source server
   - input schema summary
   - safety hints
5. Add an invocation form generator for simple JSON-schema-like object inputs.
6. Add result rendering for:
   - text
   - resource/text blocks
   - image metadata or downloadable references if present
   - structured JSON fallback
7. Preserve current MCP server management capabilities.

### Files Likely Touched

- `../llmservercontrol/LLMServerControl/Services/APIClient.swift`
- `../llmservercontrol/LLMServerControl/Services/AppState.swift`
- `../llmservercontrol/LLMServerControl/Models/APIModels.swift`
- `../llmservercontrol/LLMServerControl/Views/MCP/MCPView.swift`
- `../llmservercontrol/LLMServerControlTests/Unit/`
- `../llmservercontrol/LLMServerControlTests/UI/`
- `../llmservercontrol/LLMServerControlTests/Integration/`

### Exit Criteria

- `llmservercontrol` supports host MCP tool search and invocation as a first-class remote client workflow.
- A user can successfully invoke a host MCP tool from an iPhone/iPad-oriented flow.
- Existing MCP server management flows still work.

### Commit

- Suggested message: `feat: add remote mcp client workflows to llmservercontrol`

---

## Phase 5: Cross-Repo End-to-End Validation and User-Facing Documentation

### Goal

Validate the real workflow across both repos and document it so a future agent or human can reproduce and extend it.

### Deliverables

- E2E scenario coverage across `llmserverplus` and `llmservercontrol`.
- Step-by-step setup docs for a host + remote client over Tailscale.
- A documented example using a host-native tool source such as iMCP.

### TDD Steps

1. Add or expand live/integration harness coverage for:
   - host with configured MCP server fixture
   - remote app pointed at non-local URL
   - remote search query returning ranked tools
   - remote invocation of host tool
2. Add one degraded-network or unavailable-server scenario test if practical.

### Implementation Tasks

1. Build a realistic fixture or harness scenario that mimics host-side reminders/search tools.
2. Confirm all major user flows:
   - connect to server
   - auth when required
   - browse servers
   - search for relevant tools
   - invoke tool
   - read result
3. Update docs in one or both repos:
   - host setup
   - remote app setup
   - example Tailscale URL usage
   - recommended bearer-token configuration even over VPN
   - known limitations
4. If any public HTTP API changed, ensure `API.md` is fully current.

### Exit Criteria

- The main user story is reproducible from docs.
- Cross-repo tests cover the happy path.
- Follow-up items are recorded, not lost in chat history.

### Commit

- Suggested message: `docs: finalize remote mcp hub workflow and e2e coverage`

---

## Phase 6: Optional Hardening - TLS, Pairing, and Extra Security

### Status

Optional. Do not block the main remote MCP workflow on this phase.

### Goal

Provide defense in depth for deployments that want more than VPN/Tailscale transport protection.

### Candidate Deliverables

- Native TLS listener support in `llmserverplus`, or documented reverse-proxy termination guidance.
- Device pairing flow for `llmservercontrol`.
- Token issuance/rotation improvements.
- Server trust UX for mobile clients.

### TDD Steps

1. Add failing auth/transport tests before implementation.
2. Add client tests for trust/pairing state if pairing is introduced.

### Implementation Options

1. Minimal option:
   - keep bearer token
   - document reverse proxy / Tailscale HTTPS usage
2. Medium option:
   - add one-time pairing code exchange to mint device token
3. Full option:
   - native TLS listener
   - certificate pinning or trust-on-first-use in client

### Exit Criteria

- Optional security layer is documented and tested.
- Core remote MCP workflow remains simple for VPN-only users.

### Commit

- Suggested message: `feat: add optional tls and pairing hardening`

---

## Recommended Increment Order

If work must pause and resume across sessions, continue in this exact order:

1. Phase 0
2. Phase 1
3. Phase 2
4. Phase 3 lexical ranking only
5. Phase 4 client UX
6. Phase 5 docs and end-to-end hardening
7. Phase 3 semantic ranking extension if still needed
8. Phase 6 optional security work

## Session Recovery Checklist

Any agent resuming work should do this first:

1. Read this file completely.
2. Check the Phase Status Ledger for the last completed phase.
3. Run `git status` in both repos.
4. Read the latest relevant tests added for the active phase.
5. Read the latest API/docs changes related to MCP.
6. Continue only from the first unchecked or incomplete step in the active phase.

## Phase Close-Out Template

At the end of each phase, append or update the following:

```md
### Phase X Close-Out

- Date completed:
- Repo(s) touched:
- Tests added:
- Verification commands run:
- Docs updated:
- Commit SHA:
- Pushed to:
- Deviations from original plan:
- Follow-up work discovered:
```

## Immediate Next Action

Phase 5 is complete. Keep Phase 6 optional and deferred unless native TLS, pairing, or additional hardening is explicitly requested.

### Phase 5 Close-Out

- Date completed: 2026-05-12
- Repo(s) touched: `llmserverplus`, `../llmservercontrol`
- Tests added:
  - `stdio servers inside app bundles prelaunch the companion app`
  - `inference log excludes non-inference traffic`
  - `default maxEntries keeps a larger request history window`
  - `archive mode preserves full persisted history`
  - `load(from:) returns default when no config file exists`
  - `GET /log/inference` route coverage in `RouterTests`
- Verification commands run:
  - `../llmservercontrol/Scripts/verify.sh`
  - `swift build`
  - `swift test`
  - `swiftlint --strict`
  - `swiftformat --lint .`
  - `periphery scan`
- Runtime validation completed:
  - Relaunched the updated `.build-xcode` `LLMServerPlusUI.app`
  - Killed existing `iMCP.app` and `imcp-server` processes before relaunch
  - Confirmed the host auto-prelaunched `iMCP.app` and reconnected `iMCP` on cold start
- Benchmark spot check completed:
  - Ran `Scripts/benchmark/run_bench.sh` against `http://127.0.0.1:5801`
  - Artifact: `results/2026-05-12-post-mcp-session-c1.results.json`
  - Compared with `results/2026-04-24-full-xcode-session-c1-c1.results.json`
  - Sampled models showed no post-MCP regression signal:
    - `mlx-community/Qwen3.5-9B-MLX-4bit` mean total `39815 ms` -> `15003 ms`
    - `lmstudio-community/GLM-4.7-Flash-MLX-6bit` mean total `40583 ms` -> `19162 ms`
    - `lmstudio-community/Phi-4-mini-reasoning-MLX-4bit` mean total `20417 ms` -> `6126 ms`
- Docs updated:
  - `API.md`
  - `README.md`
  - `mcp-plan.md`
  - `../llmservercontrol/README.md`
- Commit SHA:
  - `llmserverplus`: `d9aae83d3513db50e4f68857b6e2636458dbe6e1`
  - `llmservercontrol`: `249beca163407d870d77a52b09f8192b61a3813a`
- Pushed to: yes
- Deviations from original plan:
  - Kept degraded-network coverage as a documented follow-up instead of a Phase 5 blocker
  - Solved host-native `iMCP` cold-start reliability generically by prelaunching any app-bundled stdio MCP companion app
- Follow-up work discovered:
  - Optional degraded-network coverage can be added later if real remote usage exposes transport fragility
  - Phase 6 remains optional hardening only

### Phase 0 Close-Out

- Date completed: 2026-05-11
- Repo(s) touched: `llmserverplus`
- Tests added:
  - `POST /mcp/messages tools/call returns proxied tool result`
  - `GET /mcp/sse returns 405 for stateless MCP hub transport`
  - `MCP proxy endpoints require bearer auth when configured`
- Verification commands run:
  - `swift test --filter MCPProxyIntegrationTests`
- Docs updated:
  - `API.md`
  - `README.md`
  - `mcp-plan.md`
- Commit SHA: 35004c0e4f449c78c67d80ff38a39df809c760e8
- Pushed to: yes
- Deviations from original plan:
  - Locked MVP transport to stateless `POST /mcp/messages`
  - Documented `/mcp/sse` as reserved but unsupported rather than implementing SSE in Phase 0
- Follow-up work discovered:
  - Phase 1 should add explicit proxy error-mapping coverage for `tools/call`

### Phase 1 Close-Out

- Date completed: 2026-05-11
- Repo(s) touched: `llmserverplus`
- Tests added:
  - `callTool preserves structured content and top-level meta from stdio server`
  - `POST /mcp/messages tools/call against stdio-backed server preserves rich payloads`
  - `POST /mcp/messages unknown tool returns isError result`
  - `concurrent remote tool calls to same stdio-backed server succeed`
  - `POST /mcp/messages tool call timeout returns error result`
- Verification commands run:
  - `swift test --filter MCPServiceTests`
  - `swift test --filter MCPProxyIntegrationTests`
  - `swift build`
  - `swift test`
  - `swiftlint --strict`
  - `swiftformat --lint .`
  - `periphery scan`
- Docs updated:
  - `API.md`
  - `mcp-plan.md`
- Commit SHA: f3aba4e0b82b491c6647f8a5738d6e7ae596ce2a
- Pushed to: yes
- Deviations from original plan:
  - Kept `/mcp/messages` on the stateless transport rather than expanding SSE support
  - Standardized current proxy error mapping on `tools/call` results with `isError: true` instead of JSON-RPC error envelopes
- Follow-up work discovered:
  - Phase 2 should decide whether the current `isError` result mapping remains the public contract for all proxy failures

### Phase 2 Close-Out

- Date completed: 2026-05-11
- Repo(s) touched: `llmserverplus`
- Tests added:
  - `tool registry refresh removes stale tools after server tool list changes`
  - `tool refresh failure clears stale tools and records lastError`
  - `refreshServers removes tools for servers no longer configured`
  - `disabled server removes its tools from aggregate listing`
  - `tool call to healthy server succeeds while another server is broken`
- Verification commands run:
  - `swift test --filter MCPServiceTests`
  - `swift build`
  - `swift test`
  - `swiftlint --strict`
  - `swiftformat --lint .`
  - `periphery scan`
- Docs updated:
  - `API.md`
  - `mcp-plan.md`
- Commit SHA: 4cd0684f40588f31f343f8e47da3dfe0208cf7bd
- Pushed to: yes
- Deviations from original plan:
  - Kept the stable identity contract at prefixed tool names without introducing a second registry abstraction
  - Did not add new health fields beyond `connected`, `toolCount`, `lastError`, and `tools`
- Follow-up work discovered:
  - Phase 3 can rely on the prefixed tool name as the stable discovery/invocation key
  - If remote UI needs more temporal diagnostics later, add them only when a concrete consumer exists

### Phase 3 Close-Out

- Date completed: 2026-05-11
- Repo(s) touched: `llmserverplus`
- Tests added:
  - `GET /mcp/tools/search routes to v1MCPToolsSearch`
  - `search tools returns ranked filtered response`
  - `search tools returns 400 when query is missing`
  - `mcp tools search returns ranked results`
  - `mcp tools search supports server filter`
  - `exact tool name match beats description-only match`
  - `prefix and server name matches contribute to score`
  - `empty query returns empty results`
  - `server filter limits matches to that namespace`
  - `limit caps the number of ranked results`
  - `synthetic 200 plus tool query returns stable top five`
  - `MCPToolSearchResponse round-trips ranked results`
- Verification commands run:
  - `swift test --filter "(MCPToolSearchIndexTests|MCPHandlerTests|RouterTests|MCPIntegrationTests)"`
  - `swift test --filter MCPToolSearchIndexTests`
  - `swift build`
  - `swift test`
  - `swiftlint --strict`
  - `swiftformat --lint .`
  - `periphery scan`
- Docs updated:
  - `API.md`
  - `mcp-plan.md`
- Commit SHA: e9eb2e89fb3f22f9e6e04b4a6ceca0c93a91c4ec
- Pushed to: yes
- Deviations from original plan:
  - Landed the MVP as a `GET /mcp/tools/search` endpoint backed by lexical scoring only
  - Did not add semantic ranking seams or feature flags yet because lexical ranking covered the current scope
- Follow-up work discovered:
  - Phase 4 can treat `MCPToolSearchResponse.results[].tool.name` as the invocation key for remote UI flows
  - If lexical relevance proves weak in real mobile usage, semantic ranking should remain an additive extension rather than replacing this endpoint

### Phase 4 Close-Out

- Date completed: 2026-05-12
- Repo(s) touched: `llmservercontrol`
- Tests added:
  - `APIClientTests.testSearchMCPTools`
  - `APIModelsTests.testMCPToolSearchResponseDecode`
  - `AppStateTests.testSearchMCPToolsLoadsRankedResults`
  - `AppStateTests.testSearchMCPToolsClearsResultsForBlankQuery`
  - `AppStateTests.testInvokeMCPToolStoresLatestResponse`
  - `MCPRemoteClientE2ETests.testRemoteMCPSearchFlow`
  - `MCPRemoteClientE2ETests.testRemoteMCPCallFlow`
  - `MCPProviderUITests.testMCPSearchShowsRankedRemoteResults`
  - `MCPProviderUITests.testMCPToolDetailAndInvocationFlow`
- Verification commands run:
  - `xcodebuild test -project "LLMServerControl.xcodeproj" -scheme "LLMServerControl" -destination "platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1" -only-testing:"LLMServerControlIntegrationTests/MCPRemoteClientE2ETests/testRemoteMCPCallFlow"`
  - `xcodebuild test -project "LLMServerControl.xcodeproj" -scheme "LLMServerControl" -destination "platform=iOS Simulator,id=6F8ABE81-DA2C-44C4-84BA-596F90BB6154" -only-testing:"LLMServerControlUITests/MCPProviderUITests"`
  - `Scripts/verify.sh`
- Docs updated:
  - `../llmservercontrol/README.md` (follow-up work still in progress for broader remote-setup docs)
  - `mcp-plan.md`
- Commit SHA: ffa2162f0cbd7fc1a7cf1b4f1e7403430b3b8c2c
- Pushed to: yes
- Deviations from original plan:
  - Kept the ranked search implementation lexical-only via the host endpoint instead of adding semantic ranking
  - Stabilized simulator verification by prebooting the target device in `Scripts/verify.sh` rather than splitting the scheme test plan
- Follow-up work discovered:
  - Phase 5 should record the host-plus-remote setup steps explicitly in both repos so future sessions do not rely on chat history
  - Optional degraded-network coverage remains a follow-up, not a Phase 4 blocker
