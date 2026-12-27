# Changelog

All notable changes to **Mizar** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

**Mac app**

- `Mizar.app` replaces the script-based install. It runs and supervises the streaming engine, offers menu bar controls, first-run setup, start at login and a diagnostics export, and recovers the engine after a crash.
- The menu bar shows engine activity, current clients and pairing requests. Optional notifications cover pairing, streams, interruptions and automatic recovery. Menus, permission prompts and engine states follow the app language in English and Simplified Chinese.
- New Mizar identity in `brand/`: logo, wordmark, app icon, palette, wallpapers, logo animation and a bilingual guide.

**Web console**

- A new console in English and Simplified Chinese. The overview shows recent CPU, GPU, memory and network activity, measured stream performance, connection shortcuts and the stream history.
- One search box on every page finds pages, actions, settings, apps and clients, in Chinese, English or by configuration key, and also searches the engine log and the stream history. ⌘K or Ctrl K jumps to it.
- Settings are grouped and come with four stream presets, per-field resets, a review of pending changes, restart indicators and portable backups. What the engine found out about the encoder is shown next to the setting it is about.
- The app library lists the apps installed on the Mac with their icons and adds one with a click, also from a remote browser. Apps can be ordered, duplicated, test launched and restarted, and any image can be the cover.
- One Clients list shows Moonlight pairings and web logins with live stream details. Administrators can rename devices, set display and input profiles, answer pairing requests, revoke single logins and disconnect a single stream.
- The stream history has retention controls, opens the log of a past stream, and shows the last connection of each device and browser.
- Diagnostics list failures first and show sockets, interfaces and the WebRTC configuration. The log view filters by time, module and stream and exports redacted results. An export includes the ten minutes of log before the last start and a summary of recent crashes, and the checks page warns for a day after a crash.
- Errors stay until they are closed and offer a retry where one makes sense. Deleting or overwriting a stream preset can be undone.

**Browser player (`/play`)**

- Until the first frame arrives, `/play` says that it is waiting for the picture. After five seconds it names the likely causes and offers to wake the display, refresh or disconnect.
- The toolbar judges stream quality. When packet loss, latency, decoding or freezes persist it says which one, and the status popover suggests what to do.
- A More panel in the toolbar holds every action that is not on the bar.
- Fit now fits the host resolution to the window once, and a separate switch keeps following the window.
- The file panel, the dock handles and the button editor can be used from the keyboard.

**Streaming**

- Fractional HiDPI scales are downscaled on the GPU with a Lanczos filter, for a sharper picture.

**Building and releasing**

- `make dmg` creates verified DMG and ZIP packages with SHA-256 checksums. A root `Makefile`, `VERSION.txt`, full-stack CI and an app bundle smoke test cover building, checking and releasing.

### Changed

**Upgrading**

- macOS 15 on Apple Silicon is the minimum.
- The product is now called Mizar. Its data is in `~/Library/Application Support/Mizar/`, received files go to `~/Downloads/Mizar`, and the engine binary is `mizar-core`. Settings and pairings in `~/.config/sunshine/` from earlier versions are not moved, so set up a password and pair devices again.
- New web passwords need at least 8 characters and are stored with scrypt. An existing password keeps working and moves to scrypt when it is changed.
- Web logins no longer expire, and the remember-me switch is gone. Valid saved logins are kept. After ten failed logins an address waits one minute, doubling up to 15, and the login page says how long.
- The Desktop entry has a new cover, a small macOS desktop. Covers made from app icons have the upright shape Moonlight expects, so it no longer stretches them.
- Moonlight clients always start with the host cursor visible. `Ctrl+Alt+Shift+N` hides or shows it for the current streams only, and an existing `show_cursor` line in `mizar.conf` is ignored.

**Streaming and engine**

- Changing resolution, orientation or HiDPI scale while streaming, and reconnecting with a different resolution, reshapes the virtual display instead of recreating it. Rotating a device takes effect sooner.
- Above 300 Hz, capture avoids a macOS limit that halves the frame rate with fullscreen Metal apps.
- A command that only runs `open` keeps the stream going even if the app takes longer than 5 seconds to start. An app added from the list that is already open comes to the front and stays open after the stream.
- The engine log is kept across restarts, up to 16 MB. `GET /api/logs` accepts `from` and `until` in Unix milliseconds.

**Browser player (`/play`)**

- The toolbar is redesigned with larger buttons, tooltips that include shortcuts, 44 px touch targets, a visible keyboard focus ring and reduced-motion support. By default it shows stream status, latency and a few everyday buttons. Saved layouts are untouched, and the old layout remains as the Full preset.
- The toolbar customizer is one list of info items and buttons with a live preview. Saved presets also restore auto-hide, edge mode, position lock and button order.
- The connect page and quick settings share one layout and the same names, and every setting that is not obvious says what it does. Sound has one mute control each for the speaker and the microphone, and a Host tab holds displays, key commands, power and disconnecting.
- Changes that only apply after reconnecting share one bar with Reconnect and Undo.
- The bitrate is one slider plus a field for an exact value. The custom frame rate and the live frame rate cap go up to 500 FPS.
- On phones, on-screen buttons are edited in place and reassigned from a keyboard-like key picker. The English interface also translates the built-in layouts, key labels and button library.
- Lock, screen off, sleep, removing the virtual display and disconnecting everyone are red and ask for a second click. Resetting settings, deleting presets and throwing away button edits also ask first.
- Drawers remember where they were dragged. The file panel takes the keyboard while it is open, so nothing typed there reaches the host.

**Web pages**

- Pages load only the views and language they show. The first script is 74 KB on the wire instead of 617 KB, which mostly helps the first visit over a slow link.
- Pages only run scripts served by the host itself.
- Status text, danger buttons and log lines have a contrast of at least 4.5:1 in both themes, and controls are larger on touch screens.

### Removed

- The settings `max_stream_resolution`, `minimum_fps_target` and `virtual_display_scale_clients`. Set a Moonlight device's display mode and scale under Clients, and use `idle_fps_enabled` with the `idle_stage1_*` and `idle_stage2_*` settings for idle frame rates. A leftover line in `mizar.conf` has no effect and is reported at startup as an unrecognized option.
- `install.sh`, the `com.lumen.stream` LaunchAgent and the remaining Sunshine and Lumen artwork.

### Fixed

**Access and privacy**

- Unpairing a Moonlight client also ends its active streams. Revoking a web login, signing out or changing the password ends the streams started with the affected logins. These actions report an error when the change cannot be saved, instead of appearing to work until the next restart.
- A login that races an administrator password change no longer stays valid. When the limit of 32 web logins is reached, the least recently used one is removed instead of the oldest.
- Log downloads and diagnostics hide tokens, credentials, sensitive headers and the home folder.
- File transfer requests follow one permission and directory policy, and the transfer drawer shows the actual server paths. Default uploads go to `~/Downloads/Mizar`, or to `~/Downloads/Mizar/webplay` when Home access is enabled.

**Host**

- Saving settings checks everything first and changes nothing when a value is rejected. A live setting restored to its default takes effect at once, and a changed display, audio device or bind address is marked as waiting for a restart.
- Turning clipboard sharing on or off takes effect at once.
- A Moonlight device name with a multi-byte character at the length limit, or with invalid text, no longer breaks the client list.
- A browser and a Moonlight client with different settings can stream at the same time without flicker. Each gets its own capture in the size, chroma and colors it asked for, instead of the format of the client that connected first.
- When the display has another shape than the stream, clicks and touches land where the pointer is instead of being off by the size of the borders.
- 4:4:4 streams no longer hang the Mac's video encoder when the picture suddenly changes to a very fine texture. Still pictures in 4:4:4 are compressed slightly more than before.
- When the Mac's video encoder stops answering, every client is told and Mizar restarts its engine. It then uses a slower software encoder until the Mac is restarted. Until now, streams stayed black without a reason.
- A stream of the virtual display follows it when it has to be recreated, instead of showing the main display.
- Switching, creating or removing a display from `/play` no longer holds up input and other clients.
- Adaptive bitrate stays under a device's own limit, also after the host limit changes.
- Restarting and quitting are announced only after the host accepted them, otherwise the reason is shown.

**Browser player (`/play`)**

- Desktop stays the selected app after an update, although its new cover changed its ID.
- Closing or leaving the page right after changing a setting no longer loses the change.
- HDR is offered only when the host's encoder supports it.
- Clicks and drags land where the pointer is even when the network drops pointer moves.
- The speaker button shows sound as off when the browser blocks autoplay or the volume is zero, and turning it on always brings sound back. On iPhone and iPad, where pages cannot change the volume, a hint replaces the slider.
- Switching the microphone off stops recording at once instead of at the next reconnect. If the browser refuses the microphone, the panel says so and offers a retry.
- A static screen is no longer counted as a freeze when the browser requests a keyframe.
- Settings, toolbar customization and popovers scroll on phones again, and scrolling to the end of a panel no longer moves the page behind it.
- The toolbar can be dragged from anywhere on it. When it is too narrow for its content on a touch screen, swipe sideways to scroll the buttons and up or down to move the toolbar.
- On touch screens, tapping a file asks before downloading. The home screen app on iPhone and iPad saves files through the share sheet, instead of opening a full-screen preview with no way back.
- Failed requests, reasons given by the host, clipboard notices and the microphone warning are shown in the language of the page.
- If the button editor cannot be loaded, for example in a tab left open across an update, the page asks for a refresh instead of doing nothing.

## [0.2.1] - 2026-12-14

### Added
- **WebRTC macOS Link-Layer QoS**: Set `SO_NET_SERVICE_TYPE` (`NET_SERVICE_TYPE_VI`
  for video, `NET_SERVICE_TYPE_VO` for audio) alongside RFC 8837 DSCP tagging in
  `libjuice`, matching the Moonlight transport path on macOS Wi-Fi.
- **Release Signing & Provenance Attestation**: Added pinned macOS signing and
  GitHub build provenance attestation support to the release workflow.

## [0.2.0] - 2026-12-13

### Added
- **WebRTC Background FPS Cap & Temporary Bitrate Scaling**: Added a background
  FPS limit option in `/play` with per-session WebRTC FPS capping and automatic
  temporary encoder bitrate scaling while backgrounded.
- **Expanded `/play` Virtual Buttons & Zoom Presets**: Expanded the on-screen
  virtual button key selector to cover the full server keyboard and added quick
  zoom presets.
- **Pipeline Stage Telemetry**: Added stage timing and split backpressure/JIT
  statistics for diagnosing macOS capture-to-encode latency.

### Changed
- **VideoToolbox Encoding & Rate-Control Tuning**:
  - Disabled the macOS `RealTime` governor on high-pixel-rate HEVC streams,
    aligned SDR colorimetry, enabled H.264 low-latency rate control, and tuned
    JIT lead and 4K micro-idle P-frame thresholds.
  - Inlined HEVC SEI/UNSPEC62 metadata, improved micro-idle sustain, and scaled
    HEVC `DataRateLimits` to `1.40x` at high bitrates.
- **Stream Transport & Dynamic FEC Performance**: Optimized macOS UDP
  `send_batch`, packet pacing, Reed-Solomon caching, and dynamic FEC bitrate
  re-budgeting; avoided LAN pacing jitter on zero-loss paths and deduplicated
  active FEC logging.
- **Documentation**: Rewrote `README.md` / `README.zh-CN.md` structure to
  clarify prebuilt Release installation, TCC permission setup, client options,
  and security boundaries.

### Fixed
- **H.264 & VideoToolbox Rate-Control Stability**: Omitted H.264
  `DataRateLimits` to avoid the Apple Silicon scene-cut latch bug, fixed
  VideoToolbox rate-control frame drops, and prevented spurious HDR10+
  activation.
- **Session Teardown & HTTPS Responsiveness**: Prevented port `47984` HTTPS
  hangs on session teardown and TLS close, made microphone redirect
  initialization lazy and bounded, and moved RTSP session cleanup to an async
  reaper.
- **macOS Tray Thread Safety**: Dispatched `tray_update` AppKit UI mutations
  onto the main queue.

## [0.1.0] - 2026-12-07

### Added
- **Standalone macOS Apple Silicon Releases**: Added automated GitHub Actions
  release workflow (`.github/workflows/release.yml`) bundling all Homebrew
  runtime libraries into `Lumen.app/Contents/Frameworks/` and publishing
  `.dmg`, `.zip`, and `SHA256SUMS.txt` on `v*` tags.
- **Native macOS VideoToolbox Pipeline (`VTCompressionSession`)**: Zero-copy
  IOSurface `CVPixelBuffer` capture-to-encode pipeline supporting H.264 (with
  Apple Silicon reference-buffer IDR fix), HEVC (including 4:4:4 10-bit), and
  AV1 (hardware-capable Apple Silicon), bounded 2-frame async backpressure,
  monotonic wall-clock PTS, parallel capture/encode threads, and mid-stream
  bitrate updates without session teardown.
- **On-Demand SDR & HDR/EDR Virtual Displays (`vd_helper`)**: Automatic
  `CGVirtualDisplay` creation and teardown per streaming session, HiDPI/Retina
  scaling (global and per-client overrides), bounded ColorSync display identity
  to prevent ICC profile buildup, and macOS 15+ 10x (1000-nit) reference EDR
  mode with HDR10, HDR10+ (Metal luminance analyzer), HLG, and Dolby Vision
  8.1/8.4 negotiation.
- **Native System Audio & Client Microphone**: Zero-config macOS system audio
  capture via Core Audio System Tap (macOS 14.2+) with clock drift compensation
  and host mute, automatic ScreenCaptureKit fallback, FEC-aligned audio silence
  gating, and client-to-host microphone mixing via CoreAudio AUHAL.
- **Built-In WebRTC Browser Client (`/play`)**: Browser streaming over HTTPS
  with AV1/H.265/H.264 up to 500 Mbps, display fit modes (`contain`/`cover`/`fill`),
  built-in and custom scene presets, configurable Opus audio, STUN/TURN with
  Coturn HMAC-SHA1 ephemeral credentials, remote/local cursor sync, iOS-style
  touch/pen passthrough, customizable on-screen button overlays, floating HUD
  themes, clipboard sync, microphone passthrough, and PWA fullscreen support.
- **Sandboxed Web File Transfer & Foundation Clipboard Sync**: Chunked HTTPS
  upload/download in `/play` defaulting to `~/Downloads/Lumen` (with explicit
  `web_files_allow_home = enabled` opt-in for `$HOME` access), plus
  bidirectional Foundation `0x5508` text, PNG, and Finder file/folder sync.
- **Adaptive Bitrate, Dynamic/Auto FEC & Idle Optimizations**: Host-ceiling
  preserving ABR, sliding-window Reed-Solomon dynamic/auto video FEC, large-frame
  UDP video pacing, and staged idle FPS ramp-down (`5 FPS` -> `0.25 FPS`).
- **Native macOS Input & Optional Virtual HID Gamepad**: Native Caps Lock /
  input-source and media-key handling, plus optional `IOHIDUserDevice` virtual
  USB controller support.
- **Open-Source Governance & Bilingual Documentation**: Added English
  `README.md`, Simplified Chinese `README.zh-CN.md`, `docs/architecture.md`,
  `docs/launchagent/com.lumen.stream.plist.example`, `SECURITY.md`,
  `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`, and expanded
  GPLv3 §5(a) / third-party `NOTICE`.

### Changed
- **Pure `GPL-3.0-only` Licensing**: Removed AGPL-licensed `libdisplaydevice`
  and `@lizardbyte/shared-web` dependencies so the entire project builds and
  ships cleanly under `GPL-3.0-only`.
- **Dedicated macOS Bundle Identifier**: Updated `CFBundleIdentifier` to
  `io.github.trimbit.lumen` (existing users upgrading from
  `dev.lizardbyte.lumen` will need to re-grant macOS Privacy & Security TCC
  permissions once).
- **Streamlined Homebrew Build Dependencies**: `install.sh --deploy` now
  installs only the required Homebrew formulas without unnecessary `icu4c@78`
  or `llvm` dependencies.
- **macOS Startup & Xcode 16 Compatibility Fixes**:
  - Lazily initialize `/api/files/*` sandbox cleanup on first file-transfer
    request so macOS `~/Downloads` TCC prompts never block Web UI startup on
    port `47990`.
  - Replaced floating-point `std::from_chars` in `hdr_capture.h` and
    `hdr_negotiation.h` with strict `std::strtod` parsing for Xcode 16 /
    macOS 15 Apple libc++ compatibility.
- **Safer Out-of-the-Box Defaults**:
  - `upnp` now defaults to `disabled` (explicit opt-in).
  - `/play` Web file transfer defaults to `~/Downloads/Lumen` instead of
    exposing `$HOME` automatically; full `$HOME` browsing requires
    `web_files_allow_home = enabled`.

### Security
- Hardened `/api/files/*` sandbox with canonical path enforcement, symlink
  escape rejection, and sensitive-path blacklisting.
- Masked TURN shared secrets in `GET /api/config` and issued short-lived
  HMAC-SHA1 TURN credentials per `/play` session.
- Documented security boundaries for `:47990`, WebRTC public deployment, and
  optional AMFI configuration in `SECURITY.md` and
  `docs/webrtc-public-direct.md`.
