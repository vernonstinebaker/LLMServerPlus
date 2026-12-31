.PHONY: lint format check dead-code clean build test install-hooks

lint:
	swiftlint --strict

format:
	swiftformat .

check:
	swiftformat --lint .

dead-code:
	Scripts/periphery-isolated.sh

build:
	swift build

test:
	Scripts/swift-test-safe.sh

clean:
	swift package clean
	rm -rf .build .build-xcode .build-periphery

install-hooks:
	install -m 755 Scripts/pre-commit.sh .git/hooks/pre-commit
