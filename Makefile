.PHONY: lint format check dead-code clean build test install-hooks

lint:
	swiftlint --strict

format:
	swiftformat .

check:
	swiftformat --lint .

dead-code:
	periphery scan

build:
	swift build

test:
	swift test

clean:
	swift package clean
	rm -rf .build

install-hooks:
	install -m 755 Scripts/pre-commit.sh .git/hooks/pre-commit
