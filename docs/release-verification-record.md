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
| L1 Static & Packaging Gates | `bash -n`, `shellcheck`, `tests/scripts/test_*.py`, Version SSOT & `.macOS(.v15)` / `LSMinimumSystemVersion=15.0` | `scripts/check.sh --static-only` (Steps 1–2) | Automated in `make check-all`, CI & Release |
| L1 Web Typecheck & Unit/Contract Tests | `vue-tsc --noEmit`, `tests/web/*.mjs` (including `test_bridge_contract.mjs` WKWebView ↔ Admin bridge/onboarding/token/restart contract) | `npm run typecheck && npm test` | Automated in `make check-all` |
| L1 Swift Host Shell Tests | `MizarCoreTests` + `EngineLifecycleTests` (IPC contract, generation isolation, >=4 restarts without crash backoff, token rotation, orphan prevention) | `swift test --package-path macos/MizarApp` | Automated in `make check-all` |
| L1 C++ Engine Tests (Isolated `HOME`) | GoogleTest suite via `./scripts/test.sh` (bundle asset resolution, 05a initial setup auth, 10 `/play` isolation & switches, IPC restart/shutdown, virtual display identity) | `./scripts/test.sh` | Automated in `make check-all` |
| L2 Packaging & Relocated Standalone Smoke | Dylib relocation (zero `/opt/homebrew`), arm64 Mach-O `minos <= 15.0`, strict codesign, relocated `scripts/smoke-test-app.sh` (assets, 05a/05b auth, `/play` isolation, IPC restart=85 / shutdown=0, missing-asset fail-closed) | `scripts/build-mizar-app.sh` + `scripts/smoke-test-app.sh` | Automated in `make check-all` (`--strict-minos` required on CI `macos-15` runner) |

---

## Test distribution

For internal tests on Apple Silicon, build from a clean checkout. Choose one signing mode.

- `MIZAR_SIGNING_IDENTITY=- make dmg` explicitly uses ad-hoc signing. Expect to grant permissions again after rebuilding.
- `MIZAR_SIGNING_IDENTITY="Mizar Local Development" make dmg` requires an existing code-signing identity in the login keychain. Use the same identity and bundle ID for repeat installations and verify TCC persistence. Keep private keys out of the repository.

Both commands write the app to `build/Mizar.app` and the DMG, ZIP and `SHA256SUMS.txt` to `build/dist/`. The packager verifies the app in a read-only mounted DMG, the Applications link, the extracted ZIP signature and both file digests. Run `make check-all` with the chosen identity on the same revision. Local packages use the `-local` suffix. Host libraries can require a newer OS. Use the strict macOS 15 runner artifact for minimum-OS testing.

### Clean-system walkthrough

1. On a clean macOS 15.x Apple Silicon system, record the OS build, tag, commit, signing mode and package digest. Verify the trusted source and compare `shasum -a 256 <DMG>` with the release manifest. A checksum from the same download site only checks file integrity.
2. Drag Mizar.app from the DMG to Applications and eject the image. Run `codesign --verify --deep --strict /Applications/Mizar.app` and inspect `codesign -dv --verbose=4 /Applications/Mizar.app`. Stop on a signature failure or unexpected identity.
3. Record the first launch result with quarantine intact. For a trusted, unnotarized internal build blocked by Gatekeeper, try **Privacy & Security → Open Anyway**. If local policy permits, after verifying provenance and integrity, inspect `xattr -p com.apple.quarantine /Applications/Mizar.app`. Only if present and needed, `xattr -d com.apple.quarantine /Applications/Mizar.app` removes this app’s download warning. Record the exception. Never use this step to pass the notarized release check.
4. Open the installed app, leave remote access off, grant Screen & System Audio Recording and Accessibility, then relaunch. Verify the local console, permissions, and English and Simplified Chinese menus after a language change and relaunch. Check app editing, settings persistence, core restart, logs and diagnostic export. Inspect exports for credentials before sharing.
5. Configure remote access for the test network. Connect another device to `/play` and check video, audio, input, clipboard and sandboxed transfers. Pair a Moonlight or VoidLink client, stream, reconnect, revoke it and confirm that it cannot reconnect. Fill in the matrix below with actual results.

Developer ID distribution requires separate authorization. Once authorized, verify Hardened Runtime on every executable, sign nested code and the disk image, submit for notarization and staple the ticket. Validate the ticket and Gatekeeper assessment on the final artifacts and repeat the clean install and stream with quarantine intact. Regenerate checksums after stapling.

## 3. L3 Manual Hardware, Clean-OS & Signing Verification Matrix

Update each row below on real target hardware before cutting a GitHub Release tag.
Allowed `Result` values: `PASS`, `FAIL`, `BLOCKED`, `UNVERIFIED`.

| ID | Category | Verification Item | macOS Version | Mac Model / Chip | Build / Commit | Result | Notes / Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `L3-01` | Install / DMG | Fresh install from release DMG into `/Applications/Mizar.app` on a clean macOS 15.0+ volume (following the test distribution instructions for internal builds, or Gatekeeper pass for Developer ID + notarized builds) | _TBD (macOS 15.0+)_ | _TBD (Apple Silicon)_ | _TBD_ | `UNVERIFIED` | Requires clean macOS 15+ VM/hardware and release DMG built on `macos-15` runner (`--strict-minos`) |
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

- [ ] `L3-01` Fresh install from DMG into `/Applications/Mizar.app` with the signing mode and Gatekeeper outcome recorded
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
