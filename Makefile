.PHONY: help build build-core build-web dev-web dev-hmr package dmg test test-cpp test-swift test-web typecheck check check-all deploy clean

help:
	@echo "Mizar development targets:"
	@echo "  make build        Build C++ core, Web UI, tests, and build/Mizar.app"
	@echo "  make build-core   Build C++ core targets only (skip Web UI)"
	@echo "  make build-web    Build Web UI bundle only"
	@echo "  make dev-hmr      Start Vite HMR dev server proxying /api to local Mizar"
	@echo "  make dev-web      Watch-build Web UI into build/assets/web (use with MIZAR_WEB_DIR)"
	@echo "  make dmg          Build and verify local DMG and ZIP in build/dist"
	@echo "  make package      Bundle and sign build/Mizar.app (reusing core if built)"
	@echo "  make test         Run all unit test suites (C++, Swift, Web)"
	@echo "  make test-cpp     Run isolated-HOME C++ GoogleTest suite"
	@echo "  make test-swift   Run Swift MizarCoreTests"
	@echo "  make test-web     Run Web UI node:test suite"
	@echo "  make typecheck    Run Vue/TypeScript static typecheck (vue-tsc)"
	@echo "  make check        Run full quality gate (lint/version/typecheck/tests)"
	@echo "  make check-all    Run full quality gate + Mizar.app packaging smoke test"
	@echo "  make deploy       Explicitly deploy build/Mizar.app to /Applications/Mizar.app"
	@echo "  make clean        Remove local build/ directory"

build:
	./scripts/build.sh
	./scripts/build-mizar-app.sh --skip-core

build-core:
	./scripts/build.sh --no-web

build-web:
	./scripts/build.sh --web-only

dev-hmr:
	npm run dev:hmr

dev-web:
	npm run dev

dmg: build
	./scripts/package-mizar.sh

package:
	./scripts/build-mizar-app.sh --skip-core

test: test-web test-swift test-cpp

test-cpp:
	./scripts/test.sh

test-swift:
	swift test --package-path macos/MizarApp --scratch-path "$${MIZAR_BUILD_DIR:-build}/.swift-build"

test-web:
	npm test

typecheck:
	npm run typecheck

check:
	./scripts/check.sh

check-all:
	./scripts/check.sh --package

deploy:
	./scripts/deploy-mizar-app.sh

clean:
	rm -rf build
