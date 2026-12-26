![Mizar](brand/visual/banner.jpg)

# Mizar

[![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000?logo=apple)](https://github.com/trimbit/mizar)
[![Latest Release](https://img.shields.io/github/v/release/trimbit/mizar)](https://github.com/trimbit/mizar/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/trimbit/mizar/ci.yml?label=CI)](https://github.com/trimbit/mizar/actions/workflows/ci.yml)
[![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)

**English** | [简体中文](README.zh-CN.md)

## What Is Mizar

**Mizar** is a native, open-source, self-hosted streaming host for Apple Silicon macOS. It packages a SwiftUI/WKWebView desktop shell (`Mizar.app`), a high-performance C++/ObjC++ streaming engine (`mizar-core`), an isolated virtual display helper (`vd_helper`), a Vue 3 management console, and a built-in WebRTC browser client (`/play`).

Connect from [Moonlight](https://moonlight-stream.org/) clients (including VoidLink and Moonlight V+) or directly from any modern browser over LAN, VPN, or self-hosted TURN.

---

## Key Capabilities

- **Native macOS App Shell (`Mizar.app`)**: Menu bar & console window, guided TCC permission onboarding, Login Item management (`SMAppService`), local control IPC, and sanitized diagnostics export.
- **Headless Virtual Displays & Hardware Encoding**: Spawns an isolated `vd_helper` subprocess to create a `CGVirtualDisplay` matching the client's resolution, refresh rate, and HiDPI scale on connect (with Metal MPS Lanczos downscaling for fractional HiDPI and native HDR support), feeding zero-copy IOSurfaces into VideoToolbox (H.264 / HEVC).
- **Native System Audio**: Defaults to Core Audio System Tap (no virtual audio driver required) with clock drift compensation, host mute, and FEC-aligned silence gating.
- **Zero-Install WebRTC Client (`/play`)**: Stream directly in a browser at `https://<mac-ip>:47990/play` with H.264 / HEVC (default macOS build does not enable AV1 encoding), display fit presets, custom virtual buttons, bidirectional clipboard sync, and sandboxed file transfer.

---

## Installation

### Requirements
- Apple Silicon Mac (`arm64`, M1 / M2 / M3 / M4)
- macOS 15 (Sequoia) or later
- **Networking**: Self-hosted only (no relay servers); connect over LAN, VPN (Tailscale / WireGuard / ZeroTier / EasyTier), or self-hosted STUN/TURN.

### Option 1 — Test a prebuilt DMG

1. Download the DMG and `SHA256SUMS.txt` from the same trusted [release](https://github.com/trimbit/mizar/releases). Compare `shasum -a 256 Mizar-v…-macos-arm64.dmg` with the DMG entry. Stop if the source or digest is in doubt.
2. Open the DMG, drag **Mizar.app** to **Applications** and run `codesign --verify --deep --strict /Applications/Mizar.app`. Ad-hoc and self-signed packages lack Apple notarization. A valid signature checks integrity but cannot establish the publisher’s identity.
3. If macOS blocks this verified test build, use **System Settings → Privacy & Security → Open Anyway**. See the [test distribution guide](docs/release-verification-record.md#test-distribution) for quarantine handling and clean-system checks.
4. Open **Mizar** from Applications and grant Screen & System Audio Recording and Accessibility. The native app follows your macOS language (English or Simplified Chinese). Relaunch it after changing the app language.

Remote browser access requires configured credentials, a policy permitting remote connections and an HTTPS listener on a non-loopback address. The indicator reports host readiness. Check connectivity separately from the client.

A new administrator password needs at least 8 characters and is stored with scrypt; one set in an earlier version keeps working until it is changed. After ten failed logins an address waits one minute, doubling up to 15 minutes. Saved browser logins keep working meanwhile. Mizar 0.2 and earlier cannot read a password saved by a newer version; after a downgrade, set it again with `/Applications/Mizar.app/Contents/MacOS/mizar-core --creds <username> <password>` and restart the engine.

Save the clipboard and Web file transfer switches to apply them immediately. If a session started without clipboard support, reconnect to negotiate it. Only administrators can change the default upload directory. Changes to the listening address or network access policy require a core restart.

### Option 2: Build from Source
Prerequisites: Xcode Command Line Tools (`xcode-select --install`) and Homebrew dependencies:
```bash
brew install cmake ninja ccache pkg-config node boost openssl@3 opus miniupnpc shellcheck
```

Build and verify locally (writes only into `build/`):
```bash
git clone https://github.com/trimbit/mizar.git
cd mizar
make build
```

Deploy explicitly to `/Applications/Mizar.app` (creates a timestamped backup and verifies code signature):
```bash
make deploy
```

> **Persistent Local Code Signing (Optional):** To preserve macOS TCC permissions across local rebuilds, create a `Self Signed Root` `Code Signing` certificate named `Mizar Local Development` in Keychain Access (`login` keychain). `scripts/build-mizar-app.sh` automatically selects it when present.

---

## Menu bar

The menu bar shows core state, current devices and the recommended Moonlight address. Click the address to copy it. Pending pairing requests highlight the PIN action. The QR code is available when remote web access is configured. Use **More** for other addresses, permissions, launch at login and core controls.

Notifications are off by default. Under **More → Notifications**, enable pairing, stream start and end, unexpected disconnections or recovery after a crash separately. macOS requests notification permission when you first opt in. Notifications may display a device name. Interruptions are reported for confirmed timeouts, failed WebRTC connections or invalid control data.

## Host Console

Open **Mizar Console** from the menu bar. Use the sidebar to manage the host or launch Web Play. The top-right menu contains language, appearance and sign-out controls.

**Overview** lists active streams and addresses. Expand a stream to see its encoder, measured video bitrate and frame rate, encode time, round-trip time and loss. Disconnecting a single stream leaves other sessions running. Restart and disconnect-all actions are in the host’s More menu.

Charts cover the last minute while the console is visible. Video rates exclude audio, error correction and transport overhead. Network counters cover the Mac’s Ethernet and Wi-Fi traffic across all apps. A dash means no usable sample, including when a client has stopped reporting network conditions or the GPU driver supplies no counter.

**Clients** lists Moonlight devices and browser profiles together, with active streams first. Expand a row to see its identity, connection history and available controls. A Moonlight pairing and a web login stay separate even when their names match. IP addresses come from a live stream or the last web login activity when available. Incoming Moonlight requests open the PIN form automatically. Select **PIN Pairing** to open it manually.

A Moonlight device profile can override display mode, refresh rate, host audio and the bitrate ceiling, and restrict keyboard, pointer, controller, clipboard and clipboard file access. The stricter host or device limit applies. Reconnect after changing a profile. Older pairings without a timestamp keep their existing credentials. Unpairing a Moonlight client also ends its active streams. Revoking a web login ends the streams started with it. To end a stream and keep the login, disconnect it in Clients or Overview. The bulk **Unpair all Moonlight clients** action also stops the streaming app and all active streams, including web streams. It preserves web logins.

Mizar groups **web logins** using a random ID stored per browser profile and site. Different browsers, private windows, or clearing site data can create separate entries. This ID never grants access. Each login has its own permissions. Web logins have no host-side time limit. Sign out, revoke the login, or change the administrator password to invalidate access. Each also ends the streams started with the affected logins. At most 32 logins are retained, with the least recently used removed first. Browser cookies are refreshed on authenticated page loads. Clearing site data or browser cookie expiry can require a new login. Existing valid saved logins migrate automatically, but an old browser cookie must still be present for its first refresh. The native console can revoke all web logins. A signed-in browser can revoke all other logins while keeping its own.

A browser generally cannot read the computer’s system name. Enter an optional device name at login or set an administrator alias under Clients. Clearing the alias restores the reported or automatic name. Existing logins acquire available details on their next visit. The host records coarse browser and OS hints, source IP and activity time in its local session store. It keeps up to 64 device profiles for repeat visits. Browser hints and names are self-reported, and IP ranges cannot reliably identify a VPN. Recent activity does not imply a live stream.

**Stream settings** and **Network & security** share a draft. Search by English or Chinese label or configuration key. Presets, resets and imported settings update the draft for review. The console distinguishes unsaved changes from settings that still need a core restart. Restarting disconnects active clients. The encoding group shows the last engine probe, including HEVC and AV1 availability, separately from the encoder and format in use by live streams. Pending switches, menu choices and numeric settings show their startup and saved values.

Backup & restore keeps up to five snapshots in the current browser. JSON exports include typed switches, numeric fields, selections and the resolution limit. Keep a separate copy of any commands, credentials and paths. These are intentionally excluded from portable backups.

**Apps** supports grid and list layouts. Drag the grip or use the arrows to reorder entries. In the native console, choose a Mac application to fill in its executable, name and icon. Review the command before saving. Test launch runs saved commands on this Mac without starting capture. Test launch and restart are blocked while a client is starting or streaming. Stopping the running app ends all hosted streams.

**Permissions & diagnostics** prioritizes failed checks and links to the corresponding settings. Its TCP and UDP table inspects only the current engine's sockets. UDP ports can be idle until a stream starts. ICE counts describe configuration, without testing servers or exposing credentials. Test reachability from the client. Exported diagnostics include the ten minutes of log before the last start and, for recent crashes of Mizar's own processes, the exception and the functions that were running.

**Logs & maintenance** filters the selected tail by level, text, module, session ID and time on the host. Session matches require an explicit identifier. Scrolling up or jumping to an issue pauses following. Export saves only the filtered, server-redacted lines. Review logs before sharing them.

**Stream history** records completed sessions locally, including the device, protocol, start and end times, resolution, average encoded video bitrate and any known disconnect reason. The default is seven days with a maximum of 500 entries. Records expire on startup, access or a new entry. Choose 1–90 days in Logs & maintenance. Turning recording off clears the history after confirmation and leaves pairings intact. The device list uses these records for last connection details.

### Static scene power saving in the web player

On the `/play` connection screen or in the in-stream settings, choose **Static scene power saving**. The default follows the host. **Off** disables idle and small-motion throttling for this stream. Under **Custom → Detailed settings**, set light and deep idle delays and frame rates. Both delays start at the last activity. Deep idle must start no earlier and use no higher frame rate than light idle.

Changes apply live and are remembered by this browser for future connections. Host defaults, other clients and the independent background frame rate limit are unaffected.

## Runtime Data & Configuration

All runtime files live in `~/Library/Application Support/Mizar/`:
- `mizar.conf` — Host configuration
- `mizar_state.json` — Paired Moonlight clients and TLS state
- `mizar.log` — Engine log file, kept across restarts (the newest 16 MB)
- `session-history.json` — Local stream history and retention preferences (owner only)
- `mizar.lock` — Single-instance lock
- `local-auth.token` — Owner-only (`0600`) loopback token for the native console

By default, `/play` uploads go directly to the sandbox root at `~/Downloads/Mizar`. With Home access enabled, the default upload folder is `~/Downloads/Mizar/webplay`.

---

## Development & Engineering Standards

Run `make toolbox` for the [local developer toolbox](docs/developer-toolbox.zh-CN.md) at `http://127.0.0.1:5173/toolbox`. The toolbox is excluded from release builds. Use `make test-toolbox` to check it separately.

```bash
make check-all   # Full quality gate: shellcheck, VERSION SSOT, vue-tsc, Web/Swift/C++ tests, Mizar.app smoke test
```

### Fast Web UI Hot Reload (No `.app` Repackaging)

- **Vite HMR Dev Server (recommended for `/play` & UI iteration):**
  ```bash
  make dev-hmr     # Starts http://127.0.0.1:5173 proxying /api -> https://127.0.0.1:47990
  ```
  Override target/bind with `MIZAR_DEV_PROXY_TARGET`, `MIZAR_DEV_HOST` (e.g. `0.0.0.0` for LAN devices), and `MIZAR_DEV_PORT`.
  The dev server speaks plain HTTP. Opened from another device, it sends the admin password and session cookie over the network unencrypted, so bind it beyond localhost only on a network you trust. The watch build below reaches other devices over the host's own HTTPS.
- **Watch Build + `MIZAR_WEB_DIR` Override (for both browser & native WKWebView):**
  ```bash
  make dev-web     # Continuously builds into build/assets/web on save
  MIZAR_WEB_DIR="$PWD/build/assets/web" /Applications/Mizar.app/Contents/MacOS/Mizar
  ```
  (`mizar-core` serves static assets directly from `MIZAR_WEB_DIR` when it points to an existing directory, and falls back to the bundled `Contents/Resources/assets/web` otherwise.)

See [docs/development-standards.md](docs/development-standards.md) and [CONTRIBUTING.md](CONTRIBUTING.md) for branching, commit conventions, versioning, cross-boundary contracts, and the release regression checklist.

The [maintenance plan (Chinese)](docs/maintenance-plan.zh-CN.md) covers upstream Sunshine updates, client compatibility checks, and independent delivery of the Web streaming module.

---

## Uninstall

Quit **Mizar**, remove `/Applications/Mizar.app`, and optionally delete user data:
```bash
rm -rf "/Applications/Mizar.app"
# Optional: remove configuration and paired client state
# rm -rf "$HOME/Library/Application Support/Mizar"
```
