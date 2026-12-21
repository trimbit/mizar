# Contributing to Mizar

Thank you for contributing to **Mizar**! Please read this guide together with
[docs/development-standards.md](docs/development-standards.md) before opening a
pull request.

---

## Prerequisites

- **Hardware:** Apple Silicon Mac (M1 / M2 / M3 / M4, `arm64`)
- **OS:** macOS 14 (Sonoma) or later (macOS 15+ for HDR virtual displays)
- **Toolchain:** Xcode Command Line Tools (`xcode-select --install`)
- **Homebrew dependencies:**
  ```bash
  brew install cmake ninja ccache pkg-config node boost openssl@3 opus miniupnpc shellcheck
  ```

---

## Quick Start

```bash
# Build C++ core, Web UI, tests, and build/Mizar.app
make build

# Run the complete local quality gate (same checks as CI)
make check-all
```

Targeted workflows:
```bash
make build-core   # Fast C++ incremental rebuild
make build-web    # Fast Web UI rebuild
make typecheck    # Vue + TypeScript static check (vue-tsc --noEmit)
make test-web     # Web UI unit tests (node --test tests/web/*.mjs)
make test-swift   # Swift host shell tests (swift test --package-path macos/MizarApp)
make test-cpp     # Isolated-HOME C++ GoogleTest suite (./scripts/test.sh)
make package      # Bundle & verify build/Mizar.app
```

> **Never** run `./build/tests/test_mizar` directly against your real `$HOME`.
> Always use `make test-cpp` or `./scripts/test.sh`.

---

## Branching & Commit Conventions

- Keep `main` always green and releasable. Develop on short-lived branches
  (`feat/<topic>`, `fix/<topic>`, `refactor/<topic>`, `chore/<topic>`).
- Use **Conventional Commits**:
  `feat(macos): ...`, `fix(play): ...`, `refactor(admin): ...`, `build(cmake): ...`, `docs: ...`.
- Update `CHANGELOG.md` under `[Unreleased]` for any user-visible change.
- Keep PRs focused (one logical change per PR) and ensure `make check-all` passes
  locally before requesting review.

---

## Repository Hygiene

- Third-party C/C++ libraries under `third-party/` are vendored directly (no Git
  submodules). Never run `git submodule` commands.
- Never commit secrets, TLS private keys, `mizar_state.json`, or personal host
  paths/IPs.
- Follow `.clang-format` for C/C++/ObjC++, keep C++ builds warning-free under
  `-DBUILD_WERROR=ON`, and keep Web TypeScript code error-free under `make typecheck`.

---

## Licensing

Mizar is licensed under **`GPL-3.0-only`** (see [LICENSE](LICENSE) and
[NOTICE](NOTICE)). Do not introduce AGPL or GPL-3.0-incompatible dependencies.
For security vulnerabilities, see [SECURITY.md](SECURITY.md).
