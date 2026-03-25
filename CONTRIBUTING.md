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

## Code Style

- Follow Swift conventions and the existing code style in the project
- No comments unless explicitly requested
- Keep functions focused and small
- Prefer protocols and dependency injection over singletons

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
