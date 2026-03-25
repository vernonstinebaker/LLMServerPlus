# Contributing to LLMServerPlus

Thanks for your interest in contributing to LLMServerPlus.

## Reporting Bugs

Use the [Bug Report](.github/ISSUE_TEMPLATE/bug_report.md) issue template. Include:

- Steps to reproduce
- Expected vs actual behavior
- macOS version, chip, and LLMServerPlus version
- Relevant logs

## Suggesting Features

Use the [Feature Request](.github/ISSUE_TEMPLATE/feature_request.md) issue template. Describe the problem you're trying to solve, not just the solution.

## Submitting Changes

1. Fork the repository
2. Create a feature branch from `main`
3. Make your changes
4. Ensure the project builds and tests pass
5. Open a pull request using the [PR template](.github/PULL_REQUEST_TEMPLATE.md)

## Development Setup

- Xcode 16 or later
- Swift 6 or later
- macOS 15 or later (for building)

```bash
git clone https://github.com/your-org/llmserverplus.git
cd llmserverplus
swift build
swift test
```

## Testing

All contributions must include tests. A pull request without tests will not be accepted.

### Unit Tests (required)

- Pure functions: test happy path + edge cases
- Codable types: encode/decode round-trip
- Parsers/formatters: valid, malformed, and empty input
- Configuration: defaults, persistence, validation
- Routing: path normalization, route matching

### Integration Tests (required for multi-component features)

- HTTP endpoints: full request → handler → response cycle
- Model discovery: scan real (temp) directory structures
- Provider proxying: mock HTTP → provider → response
- Server lifecycle: start → bind → request → stop

### UI Tests (required for SwiftUI views)

- Onboarding: first launch → directory selection → persistence
- Menu bar: status item, start/stop toggle
- Settings: value changes persist

### Running Tests

```bash
swift test            # Run all tests
swift test --filter InferenceTests   # Run a specific test target
```

## Code Style

- Follow Swift conventions and the existing code style in the project
- No comments unless explicitly requested
- Keep functions focused and small
- Prefer protocols and dependency injection over singletons
- Use `actor` for thread-safe state
- All DTOs must be `Codable`
- Tests mirror source structure: `Sources/Inference/ModelDiscovery.swift` → `Tests/InferenceTests/ModelDiscoveryTests.swift`

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
