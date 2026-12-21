# Mizar Release Verification Record (L3 Manual Acceptance)

This document records **L3 manual release acceptance verification** for **Mizar**
(`Mizar.app`, Bundle ID `io.github.trimbit.mizar`), aligned with
[docs/development-standards.md](development-standards.md) Section 6.

> **Recording Policy:** Never mark an unrun hardware, clean-OS, or code-signing check as
> `PASS`. Passing `make check-all` on a developer machine (especially a newer host OS such
> as macOS 26 with local Homebrew dylibs) proves **L1/L2 automated gates only** — it does
> **not** substitute for clean macOS 15+ installation, TCC permission persistence,
> virtual display/audio hardware capture, or external client streaming verification.

---

## 1. Candidate Build Metadata

| Field | Value |
| --- | --- |
| Target Version (`VERSION.txt`) | `0.3.0` |
| Bundle Build (`CFBundleVersion`) | `0.3.0` (or CI `0.3.0.<run_number>`) |
| Git Commit (`MizarGitCommit`) | _TBD (fill with release tag commit SHA)_ |
| Release Channel (`MizarReleaseChannel`) | _TBD (`dev` / `prerelease` / `release`)_ |
| Signing Identity | _TBD (`-` ad-hoc / `Mizar Local Development` / `Developer ID Application`)_ |
| Notarization & Staple Status | _UNVERIFIED (not yet configured for initial release)_ |
| Verification Date (UTC) | _TBD_ |
| Verifier | _TBD_ |

---

## 2. Automated Gate Baseline (L1 & L2)

Before starting L3 manual checks, the exact release commit must pass `make check-all`
(with `--strict-minos` on a macOS 15 CI/Release runner for distributable artifacts):

| Gate | Scope | Expected Evidence | Local / CI Status |
| --- | --- | --- | --- |
| L1 Static & Packaging Gates | `bash -n`, `shellcheck`, `test_sync_mizar_shared.py`, `test_packaging_gates.py`, Version SSOT & `.macOS(.v15)` / `LSMinimumSystemVersion=15.0` | `scripts/check.sh` Steps 1–2 | Automated in `make check-all` |
| L1 Web Typecheck & Unit/Contract Tests | `vue-tsc --noEmit`, `tests/web/*.mjs` (including `test_bridge_contract.mjs` WKWebView ↔ Admin bridge/onboarding/token/restart contract) | `npm run typecheck && npm test` | Automated in `make check-all` |
| L1 Swift Host Shell Tests | `MizarCoreTests` + `EngineLifecycleTests` (IPC contract, generation isolation, >=4 restarts without crash backoff, token rotation, orphan prevention) | `swift test --package-path macos/MizarApp` | Automated in `make check-all` |
| L1 C++ Engine Tests (Isolated `HOME`) | GoogleTest suite via `./scripts/test.sh` (bundle asset resolution, 05a initial setup auth, 10 `/play` isolation & switches, IPC restart/shutdown, virtual display identity) | `./scripts/test.sh` | Automated in `make check-all` |
| L2 Packaging & Relocated Standalone Smoke | Dylib relocation (zero `/opt/homebrew`), arm64 Mach-O `minos <= 15.0`, strict codesign, relocated `scripts/smoke-test-app.sh` (assets, 05a/05b auth, `/play` isolation, IPC restart=85 / shutdown=0, missing-asset fail-closed) | `scripts/build-mizar-app.sh` + `scripts/smoke-test-app.sh` | Automated in `make check-all` (`--strict-minos` required on CI `macos-15` runner) |

---

## 3. L3 Manual Hardware, Clean-OS & Signing Verification Matrix

Update each row below on real target hardware before cutting a GitHub Release tag.
Allowed `Result` values: `PASS`, `FAIL`, `BLOCKED`, `UNVERIFIED`.

| ID | Category | Verification Item | macOS Version | Mac Model / Chip | Build / Commit | Result | Notes / Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `L3-01` | Install / DMG | Fresh install from release DMG into `/Applications/Mizar.app` on a clean macOS 15.0+ volume (including `xattr -cr` instructions for ad-hoc builds, or Gatekeeper pass for Developer ID + notarized builds) | _TBD (macOS 15.0+)_ | _TBD (Apple Silicon)_ | _TBD_ | `UNVERIFIED` | Requires clean macOS 15+ VM/hardware and release DMG built on `macos-15` runner (`--strict-minos`) |
| `L3-02` | Onboarding & TCC | First-run onboarding: Screen Recording + Accessibility permissions requested, detected accurately after relaunch, and persisted; verify both "Skip remote access for now" (local-only console) and enabling remote admin credentials | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires clean TCC database & interactive macOS System Settings grant |
| `L3-03` | Virtual Display & Metal | Headless / fractional HiDPI virtual display creation (`vd_helper` permanent Mizar identity), ColorSync/WindowServer ghost-display stability across repeated sessions, Metal Lanczos downscaling, and clean teardown | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires physical Apple Silicon GPU/display pipeline & real `CGVirtualDisplay` session |
| `L3-04` | Core Audio Tap | Core Audio System Tap capture during active stream (audio playback, silence gate, host mute/unmute, optional microphone redirect) | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires real macOS System Audio Recording TCC grant & audio hardware |
| `L3-05` | Built-in `/play` WebRTC | End-to-end `/play` browser streaming from an external LAN/remote device (video, audio, keyboard/mouse/gamepad input, clipboard sync toggle, sandboxed file upload/download & switch enforcement, `/play` cookie blocked from Admin Console) | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires real browser client + live capture/encoder session |
| `L3-06` | Moonlight / VoidLink | Fresh Moonlight / VoidLink client PIN pairing (`~/Library/Application Support/Mizar/mizar_state.json`), streaming launch, reconnect, and unpair revocation | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires external Moonlight / VoidLink client device |
| `L3-07` | Upgrade-in-Place & Signing | Upgrade `/Applications/Mizar.app` in-place from previous release: preserves `~/Library/Application Support/Mizar/` (`mizar.conf`, `mizar_state.json`, `apps.json`) and preserves TCC permissions when signed with a pinned certificate | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Requires prior installed release + pinned signing certificate |
| `L3-08` | Strict macOS 15 Compatibility | Launch CI/Release artifact (built on `macos-15` with `--strict-minos`, zero dylibs > `15.0`) on actual macOS 15.0–15.x Apple Silicon hardware without dynamic loader (`dyld`) or symbol errors | _TBD (macOS 15.x)_ | _TBD (Apple Silicon)_ | _TBD_ | `UNVERIFIED` | Local dev host is newer macOS with newer Homebrew dylibs; must verify `macos-15` CI artifact on macOS 15 hardware |
| `L3-09` | Distribution Signing / Notarization | *(When Apple Developer certificate is authorized)* Verify Developer ID Application signature, Hardened Runtime entitlements, Apple Notarization, and `xcrun stapler validate` on DMG + `Mizar.app` | _TBD_ | _TBD_ | _TBD_ | `UNVERIFIED` | Pending Apple Developer signing credentials & release authorization (tracked in P2-16) |

---

## 4. Release Sign-Off Checklist (Mirrors `docs/development-standards.md` §6)

- [ ] `L3-01` Fresh install from DMG into `/Applications/Mizar.app` (`xattr -cr` on ad-hoc builds)
- [ ] `L3-02` First-run onboarding: Screen Recording + Accessibility permissions detected and persisted
- [ ] `L3-03` Headless / fractional HiDPI virtual display creation, Metal Lanczos downscaling, and clean teardown
- [ ] `L3-04` Core Audio System Tap audio capture (including silence gate and host mute)
- [ ] `L3-05` Built-in `/play` WebRTC stream (video, audio, input, clipboard, sandboxed file transfer)
- [ ] `L3-06` Moonlight / VoidLink client pairing (`mizar_state.json`) and streaming
- [ ] `L3-07` Upgrade-in-place preserves `~/Library/Application Support/Mizar/` and (when using a pinned cert) TCC permissions
- [ ] `L3-08` Strict `macos-15` CI artifact boots and streams cleanly on macOS 15.x hardware
- [ ] `L3-09` *(If Developer ID cert configured)* Developer ID + Hardened Runtime + Notarization + Staple verified

---

## 5. Issues / Deviations Observed During Manual Verification

| ID | Severity | Description | Follow-up Issue / Commit |
| --- | --- | --- | --- |
| _None yet_ | — | No L3 manual hardware runs have been executed on this branch yet. | — |
