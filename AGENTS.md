# AGENTS.md

Instructions for AI agents working on LLMServerPlus.

## Project Context

LLMServerPlus is a focused macOS application that serves local MLX models and proxies to remote providers (OpenAI, Gemini). It exposes OpenAI-compatible (`/v1/chat/completions`) and Anthropic-compatible (`/v1/messages`) API endpoints.

- **Reference implementation:** [Osaurus](https://github.com/anomalyco/osaurus) at `/Volumes/EnvoyUltra/Programming/Swift/osaurus/`
- **Implementation plan:** See `PLAN.md`
- **Scope:** Local model serving + remote provider proxying. No agents, memory, sandbox, plugins, voice, or other agentic features.

## Definition of Done

A task is **not done** until all of the following are true:

### 1. Code Compiles
- `swift build` succeeds with no errors
- `swift test` compiles all test targets

### 2. Tests Pass
- `swift test` passes with zero failures
- New functionality requires tests per the tiers below

### 3. Test Coverage Requirements

Every change must include appropriate tests:

**Unit Tests** (required for all non-trivial code):
- Pure functions: test input → output for happy path + edge cases
- DTOs/Codable types: encode/decode round-trip
- Parsers/formatters: valid input, malformed input, empty input
- Configuration: defaults, persistence, validation
- Routing: path normalization, route matching

**Integration Tests** (required for any feature involving multiple components):
- HTTP endpoints: full request → handler → response cycle (use mock inference for speed)
- Model discovery: scan real (temp) directory structures
- Provider proxying: mock HTTP server → provider client → response formatting
- MCP: client → server → tool call → response
- Server lifecycle: start → bind → accept request → stop

**UI Tests** (required for SwiftUI views):
- Onboarding flow: first launch → directory selection → completion → persistence
- Menu bar: status item presence, start/stop toggle, status indicator
- Settings: value changes persist across reopens

### 4. Lint / Typecheck
- Run `swift build` to verify no warnings (treat warnings as errors where possible)
- No unused imports, no dead code

### 5. Documentation
- Public API surfaces have clear parameter/return documentation (only if requested)
- README updated if user-facing behavior changes
- PLAN.md updated if implementation deviates from the plan

## Code Style

- Follow Swift conventions and existing project patterns
- No comments unless explicitly requested by the user
- Keep functions focused and small
- Prefer protocols and dependency injection over singletons
- Use `actor` for thread-safe state (not classes with locks)
- All DTOs must be `Codable`
- Use `IkigaJSON` for JSON encoding/decoding (not Foundation's JSONEncoder/Decoder)

## File Organization

- One primary type per file
- File name matches the primary type name
- Tests mirror source structure: `Sources/Inference/ModelDiscovery.swift` → `Tests/InferenceTests/ModelDiscoveryTests.swift`

## Working with Osaurus Reference Code

When porting code from osaurus:
1. Read the original file at `/Volumes/EnvoyUltra/Programming/Swift/osaurus/Packages/OsaurusCore/`
2. Remove singleton dependencies — inject them via init parameters
3. Remove `@MainActor` annotations unless the code genuinely needs the main thread
4. Remove imports of features we don't have (Memory, Sandbox, Voice, etc.)
5. Preserve the core logic — the MLX inference pipeline, KV cache, and API format translation are battle-tested

## Common Commands

```bash
swift build                          # Build the project
swift test                           # Run all tests
swift run llmserverplus serve        # Start the server
swift run llmserverplus list         # List available models
swift run llmserverplus serve --port 5801 --models-dir /path/to/models
```
