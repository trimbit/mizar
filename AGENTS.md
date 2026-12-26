# AGENTS.md

Engineering rules and workflow red lines for AI coding agents and contributors
working in **Mizar** (`https://github.com/trimbit/mizar`).

---

## 1. Product Identity & Architecture

- **Product:** **Mizar** (`Mizar.app`, Bundle ID `io.github.trimbit.mizar`)
- **Platform:** Apple Silicon macOS 15+ (`arm64`)
- **License:** **`GPL-3.0-only`** — never introduce AGPL or GPL-3.0-incompatible
  dependencies.
- **Vendored Dependencies (No Submodules):** All C/C++ dependencies under
  `third-party/` are committed directly as regular Git trees. **NEVER** run
  `git submodule init`, `git submodule update`, or `--recurse-submodules`.
- **Single Source of Truth for Version:** Root [VERSION.txt](VERSION.txt) file. Keep
  `VERSION.txt`, `package.json`, and `macos/MizarApp/Resources/Info.plist` in sync
  (enforced by `./scripts/check.sh` and CI).
- **Runtime Data Directory:** `~/Library/Application Support/Mizar/`
  (`mizar.conf`, `mizar_state.json`, `mizar.lock`, `mizar.log`,
  `local-auth.token`, `credentials/`).
- **Components inside `Mizar.app`:**
  - `Contents/MacOS/Mizar` — SwiftUI / WKWebView host shell (`macos/MizarApp`)
  - `Contents/MacOS/mizar-core` — C++/ObjC++ streaming engine (`src/`)
  - `Contents/MacOS/vd_helper` — Isolated `CGVirtualDisplay` subprocess
  - `Contents/Resources/assets/web/` — Vue 3 + TypeScript admin SPA & `/play` WebRTC client
  - `Contents/Frameworks/` — Relocated non-system dylibs (zero `/opt/homebrew` refs)

---

## 2. Standard Developer Commands (`Makefile`)

Always use the unified `Makefile` targets (or the underlying `scripts/*.sh`).
Build scripts write strictly into the local checkout's `build/` directory and
**never** touch `/Applications/Mizar.app`, `~/Library/Application Support/Mizar/`,
or code-signing keychains:

```bash
make build        # Build C++ core, Web UI, tests, and build/Mizar.app
make build-core   # Incremental C++ core + test_mizar only (skip Web UI)
make build-web    # Vite Web UI only
make dev-hmr      # Vite HMR dev server (proxies /api -> local Mizar HTTPS)
make dev-web      # Watch-build Web UI into build/assets/web (use with MIZAR_WEB_DIR)
make package      # Bundle & sign build/Mizar.app (reuses built core)
make test         # Run all unit tests (Web + Swift + isolated-HOME C++)
make typecheck    # Run Vue/TypeScript typecheck (vue-tsc --noEmit)
make check        # Full quality gate (shell, VERSION, typecheck, all tests)
make check-all    # Full quality gate + Mizar.app packaging smoke test
```

Underlying scripts:
- `./scripts/build.sh` (`--no-web`, `--web-only`, `--no-tests`, `--reconfigure`)
- `./scripts/test.sh` (runs `build/tests/test_mizar` inside an isolated `mktemp` `HOME`)
- `./scripts/build-mizar-app.sh` (`--skip-core`, `--no-web`, `--version`, `--build-version`, `--channel`, `--git-commit`, `--strict-minos`, `--sign-identity`)
- `./scripts/smoke-test-app.sh` (`--app`) — isolated standalone `Mizar.app` bundle smoke test
- `./scripts/check.sh` (`--package`, `--gtest-filter`)
- `./scripts/deploy-mizar-app.sh` — **Explicit deploy only** (see Section 3)

Notes:
- Every checkout / worktree **must** use its own `build/` directory.
- **Web UI Hot Reload (No Repackaging):** When iterating on Web UI
  (`src_assets/common/assets/web/`), do **not** run `make package` / `make deploy`
  on every edit. Prefer `make dev-hmr` (`http://127.0.0.1:5173`, proxying `/api`
  to `https://127.0.0.1:47990`; override with `MIZAR_DEV_HOST`, `MIZAR_DEV_PORT`,
  `MIZAR_DEV_PROXY_TARGET`), or `make dev-web` (`vite build --watch`) combined
  with `MIZAR_WEB_DIR="$PWD/build/assets/web"` on `mizar-core` / `Mizar.app`
  (works for both browser `/play` and native WKWebView on refresh). Only
  repackage/deploy when finishing a milestone or explicitly requested.
- When invoking CMake manually, **always** pass `-DBUILD_DOCS=OFF` and
  `-DSUNSHINE_BUILD_HOMEBREW=OFF`.
- Never run `./build/tests/test_mizar` directly with the host's real `$HOME`—
  always use `./scripts/test.sh` or `make test-cpp`.

---

## 3. Explicit Deployment & Signing

- **NEVER** run `make deploy` or `./scripts/deploy-mizar-app.sh` unless the user
  explicitly asks to deploy to `/Applications/Mizar.app`.
- **TCC Permission Stability:** macOS Screen Recording, Accessibility, System
  Audio Recording, and Microphone permissions bind to Bundle ID
  (`io.github.trimbit.mizar`) + code signature.
  - Local dev builds auto-select `Mizar Local Development` (self-signed
    certificate in `login` keychain) if present, otherwise fall back to ad-hoc `-`.
  - Release artifacts are signed with a pinned self-signed cert (when configured)
    or ad-hoc `-` without Apple notarization.
- **Process Ownership:** `Mizar.app` directly supervises `mizar-core` and
  handles Login Item startup via `SMAppService`. Do not create manual
  `LaunchAgents` plists.

---

## 4. Engineering Quality & Delivery Standards

See [docs/development-standards.md](docs/development-standards.md) for full
conventions covering:
- Branching & Conventional Commits (`feat(scope):`, `fix(scope):`, etc.)
- Versioning & `CHANGELOG.md` updates
- Cross-boundary contracts (Unix socket IPC, WKWebView bridge, Admin API, `vd_helper`)
- L1 / L2 / L3 testing & pre-release verification checklist

---

## 5. Hard Red Lines (Never Violate)

1. **NEVER delete or reset `~/Library/Application Support/Mizar/mizar_state.json`**
   (or any user's real paired client state / credentials).
2. **NEVER deploy to `/Applications/Mizar.app`** unless explicitly requested.
3. **NEVER run `./build/tests/test_mizar` without an isolated `HOME`** — always
   use `./scripts/test.sh` or `make test-cpp`.
4. **NEVER run `git submodule init`, `git submodule update`, or
   `--recurse-submodules`**.
5. **NEVER omit `-DBUILD_DOCS=OFF`** in manual CMake invocations.
6. **NEVER open GUI popups or block on interactive prompts** in scripts or CI.
7. **NEVER run a live streaming test outside
   [docs/live-testing.zh-CN.md](docs/live-testing.zh-CN.md)**: agree on the test
   sheet with the user first, connect one client at a time with all others fully
   closed, and turn off every automatic frame rate, bitrate and resolution
   reduction. Results from runs that break these rules are void.
