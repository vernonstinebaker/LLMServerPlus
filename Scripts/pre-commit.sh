#!/bin/bash

echo "Running SwiftLint..."
if ! command -v swiftlint &> /dev/null; then
    echo "Error: SwiftLint not installed. Run: brew install swiftlint"
    exit 1
fi

swiftlint --strict
LINT_EXIT_CODE=$?

if [ $LINT_EXIT_CODE -ne 0 ]; then
    echo "SwiftLint found issues. Please fix them before committing."
    exit 1
fi

echo "Running SwiftFormat check..."
if ! command -v swiftformat &> /dev/null; then
    echo "Error: SwiftFormat not installed. Run: brew install swiftformat"
    exit 1
fi

swiftformat --lint .
FORMAT_EXIT_CODE=$?

if [ $FORMAT_EXIT_CODE -ne 0 ]; then
    echo "SwiftFormat found formatting issues. Run 'make format' to auto-fix."
    exit 1
fi

echo "All checks passed."
exit 0
