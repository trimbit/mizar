# Mizar Engineering & Product Development Standards

This document defines the engineering standards that keep **Mizar** shippable as
a native macOS product rather than an ad-hoc prototype.

---

## 1. Product Identity & Directory Contract

| Scope | Canonical Value |
| --- | --- |
| Product / App Bundle | `Mizar.app` (`/Applications/Mizar.app`) |
| Bundle Identifier | `io.github.trimbit.mizar` |
| Executables inside App | `Contents/MacOS/Mizar` (SwiftUI shell), `mizar-core` (C++ engine), `vd_helper` |
| User Data Directory | `~/Library/Application Support/Mizar/` |
| Core Runtime Files | `mizar.conf`, `mizar_state.json`, `mizar.lock`, `mizar.log`, `local-auth.token` |
| Default File Transfer Dir | `~/Downloads/Mizar` (sandbox root) or `~/Downloads/Mizar/webplay` (Home access enabled) |
| Web Session Cookie | `mizar_session` |
| Control IPC Socket | `/tmp/mizar-<uid>/control.sock` |
| Local Dev Codesign Cert | `Mizar Local Development` (self-signed, login keychain) |

Rules:
- **No dual-track installations:** `Mizar.app` owns the lifecycle of `mizar-core`
  and Login Item registration (`SMAppService`). Manual `LaunchAgents` plists are
  not supported.
- **No unbundled runtime dependencies:** Every non-system shared library linked
  by `mizar-core` or `vd_helper` must be relocated into
  `Mizar.app/Contents/Frameworks/` and verified clean of `/opt/homebrew` paths.

---

## 2. Single Source of Truth for Versioning

- The root [VERSION.txt](../VERSION.txt) file holds the canonical semantic version
  (`MAJOR.MINOR.PATCH`, e.g. `0.3.0`).
- `CMakeLists.txt` and `scripts/build-mizar-app.sh` read `VERSION.txt` directly.
- `package.json` and `macos/MizarApp/Resources/Info.plist` must match `VERSION.txt`
  and declare `LSMinimumSystemVersion = 15.0` (verified automatically by `./scripts/check.sh`,
  CI, and Release workflows).
- Bundle version fields are strictly validated by `scripts/build-mizar-app.sh`:
  - `CFBundleShortVersionString` (`--version`) must be `MAJOR.MINOR.PATCH` (e.g. `0.3.0`).
  - `CFBundleVersion` (`--build-version`) must be a numeric dotted build string (e.g. `0.3.0` for
    stable releases or `0.3.0.<run_number>` for prerelease/dev builds); git commit SHAs and
    release channels are recorded in `MizarGitCommit` / `MizarReleaseChannel` rather than
    polluting bundle version strings.
- When cutting a release:
  1. Bump `VERSION.txt`, `package.json`, and `macos/MizarApp/Resources/Info.plist` in
     a dedicated `chore(release): bump version to X.Y.Z` commit.
  2. Move `CHANGELOG.md` `[Unreleased]` items into `[X.Y.Z] - YYYY-MM-DD`.
  3. Tag `vX.Y.Z` on `main` and push the tag to trigger `.github/workflows/release.yml`.

---

## 3. Git Workflow & Commit Discipline

- **Protected trunk (`main`):** Never accumulate dozens of unreviewed commits
  directly on local `main`. Work on short-lived branches (`feat/`, `fix/`,
  `refactor/`, `chore/`, `docs/`) and merge via PR after CI passes.
- **Conventional Commits:**
  `<type>(<scope>): <imperative summary>`
  - Types: `feat`, `fix`, `refactor`, `perf`, `test`, `build`, `ci`, `docs`, `chore`
  - Scopes: `macos`, `core`, `webrtc`, `play`, `admin`, `ipc`, `cmake`, `release`
- **Small, reversible commits:** One logical concern per commit; verify before
  committing.

---

## 4. Multi-Stack Quality Gates

Every PR and local pre-push check must pass `make check-all`:

1. **Shell & Scripts:** `bash -n scripts/*.sh` and `shellcheck -S warning scripts/*.sh`.
2. **Version SSOT & macOS 15.0 Baseline:** `VERSION.txt` == `package.json` == `Info.plist`, `LSMinimumSystemVersion == 15.0`, and `macos/MizarApp/Package.swift` targets `.macOS(.v15)`.
3. **Web (Vue 3 + TypeScript + `/play`):**
   - `npm run typecheck` (`vue-tsc --noEmit` with `strict: true` in `tsconfig.json`)
   - `npm test` (`node --test tests/web/*.mjs`)
4. **Swift Host Shell (`macos/MizarApp`):**
   - `swift test --package-path macos/MizarApp`
   - Release build via `scripts/build-mizar-app.sh`
5. **C++ / ObjC++ Engine (`src/`):**
   - Zero warnings under `-DBUILD_WERROR=ON` and `-DBUILD_DOCS=OFF`
   - Isolated-`HOME` GoogleTest suite via `./scripts/test.sh`
6. **App Bundle Integrity & Standalone Smoke Test:**
   - `scripts/build-mizar-app.sh --skip-core` verifies zero `/opt/homebrew`
     dependencies, all required resources present, arm64 Mach-O `minos <= 15.0`
     (always enforced on self-built `Mizar`, `mizar-core`, and `vd_helper`;
     enforced on all nested dylibs under `--strict-minos` / `CI=true`, with
     clear warnings for newer local host Homebrew dylibs), and
     `codesign --verify --deep --strict build/Mizar.app`.
   - `scripts/smoke-test-app.sh --app build/Mizar.app` copies the bundle outside
     the repository and verifies isolated standalone runtime operation and
     explicit failure when bundled resources are removed.

---

## 5. Cross-Boundary Contracts

Changes crossing any of the following boundaries must update both sides and
include unit/contract tests in the same PR:

1. **Swift Shell ↔ `mizar-core` Control IPC (`src/local_control.*` ↔ `ControlSocketClient.swift`):**
   JSON-over-Unix-socket status/control messages and `local-auth.token` file
   permissions (`0600`, no symlinks, owner-only).
2. **WKWebView ↔ Vue Admin SPA (`ConsoleWebView.swift` ↔ `admin/lib/mizarBridge.ts`):**
   Strict loopback origin enforcement (`127.0.0.1`/`localhost`), explicit RPC
   method allowlist, and in-memory-only local auth token injection. Lifecycle
   changes only update status: the page stays loaded unless the port or token
   changes, and only `tokenRotated` checks the login again.
3. **`mizar-core` ↔ `vd_helper` (`src/platform/macos/virtual_display*` ↔ `vd_helper.m`):**
   Stable virtual display serial assignment, backing-pixel geometry reporting,
   and clean subprocess teardown.
4. **Admin HTTP API (`src/confighttp.cpp` ↔ `admin/lib/api.ts`):**
   Authenticated routes, secret redaction in diagnostics/logs, and atomic config
   writes.

---

## 6. Three-Tier Testing & Release Checklist

- **L1 Unit Tests (every commit / PR):** `make test` (C++ + Swift + Web).
- **L2 Packaging Smoke Test (CI & pre-release):** `make check-all` builds
  `build/Mizar.app`, checks dylib closure, arm64 Mach-O `minos <= 15.0`,
  strict codesign, and runs the isolated standalone `scripts/smoke-test-app.sh`
  harness.
- **Live streaming tests (any test with a real client, including the L3 streaming items):** follow [live-testing.zh-CN.md](live-testing.zh-CN.md). One client at a time, every automatic frame rate and quality reduction off, fixed motion content.
- **L3 Hardware Regression Checklist (before every GitHub Release tag — record results in [release-verification-record.md](release-verification-record.md)):**
  - [ ] Fresh install from DMG into `/Applications/Mizar.app` with the signing mode and Gatekeeper outcome recorded
  - [ ] First-run onboarding: Screen Recording + Accessibility permissions detected and persisted
  - [ ] Headless / fractional HiDPI virtual display creation, Metal Lanczos downscaling, and clean teardown
  - [ ] Core Audio System Tap audio capture (including silence gate and host mute)
  - [ ] Built-in `/play` WebRTC stream (video, audio, input, clipboard, sandboxed file transfer)
  - [ ] Moonlight / VoidLink client pairing (`mizar_state.json`) and streaming
  - [ ] Upgrade-in-place preserves `~/Library/Application Support/Mizar/` and (when using a pinned cert) TCC permissions
