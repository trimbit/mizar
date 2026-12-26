# Changelog

All notable changes to **Mizar** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Notifications in the console stay above every dialog. Errors stay until they are closed and offer a retry where one makes sense, and deleting or overwriting a stream preset can be undone.
- Until the first frame arrives, `/play` says that it is waiting for the picture instead of showing a smooth stream. After five seconds it names the likely causes and offers to wake the display, refresh or disconnect.
- Folders and files in the `/play` file panel can be opened and downloaded from the keyboard, the arrow keys move through the list, and Backspace goes to the parent folder. Dock handles and the button editor respond to Tab, Enter and Space.
- New Mizar identity in `brand/`: logo, wordmark, app icon, palette, wallpapers, logo animation and a bilingual guide. The dial follows contours of equal light computed from the real brightness ratio of Mizar and Alcor.
- Group web logins by browser profile, show device and activity details, and support optional names, administrator aliases, and separate login revocation and stream disconnection.

- The menu bar shows engine activity, current clients and pairing requests. Optional local notifications cover pairing, streams, interruptions and automatic core recovery.
- Local stream history supports retention controls, log lookup for each stream and last connection details for paired devices and browsers.
- Diagnostics prioritize failures and show local sockets, interfaces and WebRTC configuration. The log viewer follows the newest line, filters by time, module and stream, and exports redacted results.
- The app library supports native Mac app selection, manual ordering, duplication, test launch and restart. The stop action identifies the running app.
- The host console shows recent CPU, GPU, memory and network activity alongside measured stream performance, connection shortcuts and live status across pages.
- Administrators can edit Moonlight device names, display and input profiles, review pending pairing requests, and revoke individual browser logins.
- Active streams have stable IDs and host-measured durations. Administrators can disconnect an individual stream without ending the others.
- Native menus, permission prompts and engine states follow the macOS app language in English and Simplified Chinese.
- `make dmg` creates local DMG and ZIP packages with SHA-256 checksums. The packaging script verifies both copies of the app and the Applications link in the mounted image.
- **Native macOS Host Shell (`Mizar.app`)**: SwiftUI/WKWebView desktop application (`io.github.trimbit.mizar`) supervising `mizar-core` and `vd_helper` with menu bar controls, onboarding, Login Item (`SMAppService`), local Unix socket IPC, and sanitized diagnostic export.
- **Vue 3 + TypeScript Admin SPA & Type-Checked `/play`**: Unified Mizar console (`admin/*`, strict `tsconfig.json`) and lazy-loaded `/play` WebRTC client (`play/*`, `tsconfig.play.json` `checkJs`, zero reverse dependency on `admin/*`) with Chinese/English localization and full `vue-tsc` coverage.
- **Metal MPS Lanczos Fractional HiDPI Downscaler**: Resolves virtual display backing size from `vd_helper` and performs hardware Lanczos downscaling for crisp fractional HiDPI capture.
- **Unified Engineering Standards & CI/Release**: Added single-source `VERSION.txt`, root `Makefile`, `scripts/check.sh`, full-stack CI (C++, Swift, Web TS/unit tests, `Mizar.app` bundle verification), `scripts/smoke-test-app.sh` isolated standalone bundle smoke testing, arm64 Mach-O `minos` verification, and hardened `Mizar.app` DMG release workflow with strict version metadata validation and isolated C++ unit tests.
- Exported diagnostics include the ten minutes of log before the last start and a summary of recent Mizar crashes. The checks page warns for a day after a crash.

### Changed

- One search box in the top bar of every page finds pages, actions, host and web streaming settings, apps and clients, in Chinese, English or by configuration key, and opens the right tab at the right row. It also looks for text in the engine log and the stream history. ⌘K or Ctrl K jumps to it. The separate search boxes of the settings, app, log and history views are gone.
- Every page starts with the same row below the top bar: its tabs on the left and its actions on the right. The row stays in place while the page scrolls. Stream history moved from the logs page to the overview, pairing and bulk revocation are tabs of the clients page, and the health check, network state, permissions and diagnostics file are tabs as well.
- The `/play` connect page and the settings pages share one layout: tabs, one card per category, and rows with the name and explanation on the left and the control on the right. The connect button is reachable from every tab. If a value on another tab is out of range, connecting opens that tab and points at the field.
- The title of every settings card is the name of its tab. The `/play` tabs are Connect, Video, Display, Codec, Audio, Input and Network. The former Other tab is gone, its settings are where the host settings have them.
- What the engine found out about the encoder is shown next to the setting it is about, so AV1 says that the current encoder does not support it. The bitrate cap is entered in Mbps, and the explanations of the host settings are shorter and avoid internal terms.
- The network state shows one address, port range or service per row.
- Adding an application lists the apps installed on the Mac with their icons, also in a remote browser, and one click adds one. It is opened the way the Finder does, so an app that is already open comes to the front and stays open after the stream. Other commands are entered in a shorter form, any image can be the cover.
- The Desktop entry has a new cover, a small macOS desktop. Covers made from app icons have the upright shape Moonlight expects, so it no longer stretches them.
- A command that only runs `open` keeps the stream going even if the app takes longer than 5 seconds to start.
- The engine log is kept across restarts, up to 16 MB. The log of a past stream shows everything written while it ran, and the log page can pick a recent stream by name and time instead of by session ID. `GET /api/logs` accepts `from` and `until` in Unix milliseconds.
- The console uses one type scale and one height for buttons, fields and dropdowns, the same as the player. On touch screens they are larger.
- Destroying the virtual display and resetting display persistence ask first. These dialogs, and those for restarting, quitting and disconnecting everyone, list the devices that are streaming.
- The app editor and the `/play` button editor ask before Escape or a click outside throws away changes. Abandoned button edits can be restored from the message that follows.
- One switch follows the newest log line. Scrolling up pauses it, returning to the end continues, and the log box uses the height of the window.
- Status text, danger buttons and log lines have a contrast of at least 4.5:1 in both themes, and native controls and scrollbars follow the theme.
- The console and `/play` load about 33 kB less compressed script, because the unused Vue template compiler is gone.
- The app icon, web console, PWA and favicon use the new identity. The web console is black, silver and warm white, so colour only marks status. Menu bar glyphs show the core state as two stars that are dark, lit or joined. The remaining Sunshine artwork is removed.
- Changing resolution, orientation or HiDPI scale while streaming, and reconnecting with a different resolution, now reshapes the existing virtual display instead of recreating it. New virtual displays query ScreenCaptureKit once instead of twice, and rotating a device no longer waits out the window-drag delay or reshapes the display twice when iOS settles its portrait height late.
- The default `/play` toolbar shows stream status, latency and a few everyday buttons instead of every control. Saved layouts are untouched; use Reset to defaults or the Suggested preset to switch. The old layout remains as the Full preset.
- Redesign the `/play` toolbar with larger, quieter icon buttons, tooltips that include shortcuts, 44 px touch targets, hand-drawn sliders, a visible keyboard focus ring and reduced-motion support. Accent color is reserved for active and primary controls.
- Opening quick settings with Ctrl+Alt+Shift+P lets you operate the panel from the keyboard. Clicking anywhere or closing the panel returns the keyboard to the host. The file panel takes the keyboard when it opens and keeps it until it closes, so nothing typed there reaches the host. Before streaming, the file panel and the toolbar panel take the focus when they open and return it to the button that opened them.
- The `/play` toolbar now judges stream quality instead of only showing "connected". When packet loss, latency, decoding or freezes persist it says which one, and the status popover suggests what to do. Low FPS on a static picture is not treated as a fault.
- Reorganize `/play` quick settings. Sound has one mute control for the speaker and one for the microphone, on/off settings are switches, one-off actions are buttons, and host displays, key commands, power and disconnecting move to a new Host tab. Rarely changed color and sound quality settings are collapsed.
- Changes that only apply after reconnecting now share one bar at the bottom of quick settings, on every tab, with Reconnect and Undo.
- `/play` can fit the host resolution to the window once with Fit now, or keep following the window with a separate switch. Picture size combines fit, crop, stretch and actual size in one choice.
- Every non-obvious `/play` setting now says what it does, including the gaming and desktop mouse modes. The connect page and quick settings use the same names and explanations.
- Name `/play` settings by their technical terms, such as jitter buffer, video renderer, adaptive bitrate (ABR) and silence suppression (DTX), and describe the exact behavior below them. The video renderer is a choice between browser native and WebGL2, and the background frame rate limit says when it applies. Punctuation follows one rule in both languages.
- On phones, the `/play` button editor now works on the buttons themselves. It opens as a slim bar, tapping a button shows a small toolbar next to it to change, resize, copy or delete it, and the settings panel moves out of the way of the button being edited.
- On phones, `/play` buttons are reassigned from a keyboard-like key picker that takes effect at once. The button name follows the key unless you typed your own. New and copied buttons land on an empty spot, and the less common settings have pages of their own.
- The English `/play` interface translates the built-in button layouts, side docks, key labels and button library, which used to stay in Chinese. Saved layouts are not changed, and names you typed are shown as they are.
- Lock, screen off, sleep, removing the virtual display and disconnecting everyone are red in `/play` and ask for a second click. Disconnecting only this page stays a single click with a mouse and asks again on touch screens. Resetting settings and deleting presets also ask first.
- Replace the `/play` bitrate presets with one slider plus a field for an exact value. The slider is linear and moves in steps of 1 Mbps. On the connect page it is as wide as the card.
- Use one set of text sizes, weights and controls across the `/play` toolbar, settings, file transfer, layout editor and connect page.
- Add a More panel to the `/play` toolbar holding every action that is not on the bar. More and Disconnect stay on screen at any width, so phones no longer need to scroll sideways to reach them.
- Rework the `/play` toolbar customizer into one list of info items and buttons, with a checkbox each for the expanded and compact toolbar, whole-column toggles and a preview drawn with the real toolbar buttons. All appearance settings sit in one collapsed section. The performance overlay view is switched only on the overlay itself.
- `/play` drawers remember where they were dragged, per drawer and across reloads. Double-clicking the title bar restores the default position, which now follows the side of the screen the toolbar is on.
- Saved toolbar presets now restore auto-hide, edge mode, position lock and button order. Built-in presets still leave behavior unchanged, and no preset changes the global accent color or blur.
- Raise the WebRTC client’s custom frame rate and live frame rate cap from 240 to 500 FPS.
- Show Moonlight pairings and web logins in one Clients list with live stream details, per-client access controls and automatic PIN prompts for incoming pairings.
- Remove time limits and the remember-me switch for web logins. Migrate valid saved logins and refresh the browser cookie when the console or player opens.
- Settings now support grouped navigation, bilingual search, four stream presets, per-field resets, pending restart indicators, draft review and portable backups.
- **Minimum macOS Baseline Aligned to macOS 15.0 (Sequoia)**: Aligned `CMakeLists.txt`, `scripts/build.sh`, `macos/MizarApp/Package.swift` (`.macOS(.v15)`), `Info.plist` (`LSMinimumSystemVersion = 15.0`), CI/Release gates, and documentation to Apple Silicon macOS 15.0+, enforcing `minos <= 15.0` on self-built binaries locally and on all bundled Mach-O binaries in CI/Release (`--strict-minos`).
- **Bundle Version & Release Metadata Validation**: Enforced `MAJOR.MINOR.PATCH` for `CFBundleShortVersionString` and numeric dotted values for `CFBundleVersion` in `scripts/build-mizar-app.sh` and `.github/workflows/release.yml`, storing release channel and git commit SHA separately in `MizarReleaseChannel` / `MizarGitCommit` and removing hardcoded `/Applications/Mizar.app` runtime asset paths from release builds.
- **Full Product Rebrand to Mizar**: Migrated runtime data directory to `~/Library/Application Support/Mizar/` (`mizar.conf`, `mizar_state.json`, `mizar.lock`, `mizar.log`), file transfer default directory to `~/Downloads/Mizar`, session cookie to `mizar_session`, and core binary to `mizar-core`.
- **Removed Legacy Packaging & LaunchAgent Paths**: Removed legacy `install.sh`, `com.lumen.stream` LaunchAgent templates, and obsolete Sunshine/Lumen bundle assets.
- Web pages load only the views and language they show, compressed and cached by the browser. The first script is 74 KB on the wire instead of 617 KB, which mostly helps the first visit over a slow link.
- New web passwords are stored with scrypt and need at least 8 characters. An existing password keeps working and moves to scrypt when it is changed.
- After ten failed logins an address waits one minute, doubling up to 15, and the login page says how long.
- Mizar's web pages only run scripts served by the host itself.

### Removed

- The settings `max_stream_resolution`, `minimum_fps_target` and `virtual_display_scale_clients`. Set a Moonlight device's display mode and scale under Clients, and use `idle_fps_enabled` with the `idle_stage1_*` and `idle_stage2_*` settings for idle frame rates. A leftover line in `mizar.conf` has no effect and is reported at startup as an unrecognized option.

### Fixed

- Application covers show in the Mizar window, not only in a browser.
- The Mizar window opens at 1080×720 again instead of its minimum size, which cut off the search field.
- Messages on the `/play` connect page are no longer hidden behind the top bar.
- On touch screens, tapping a file in the `/play` file panel asks before downloading. The home screen app on iPhone and iPad saves files through the share sheet, instead of opening a full-screen preview with no way back. The hidden files button now says what it did.
- The console no longer disappears while the app loses contact with the core for a moment. It stays loaded with a small notice, and only a new port or token reloads it.
- Unsaved settings survive a lost login, a password change and a short interruption. When the host does not confirm a sign-out, the login page still shows right away. It says whether the host gave no answer or returned an error, and that the session on the host may still be valid. A host that cannot be reached at startup gets its own page that keeps retrying.
- Failed requests in the console and in `/play` are described in the language of the page as no answer, a timeout or an HTTP error, instead of with the browser's own English message.
- Reasons given by the host, clipboard notices, the microphone warning and errors when importing a button layout follow the language of the page. They used to be in English only.
- Restarting and quitting are announced only after the host accepted them, otherwise the reason is shown. A display scale that could not be saved goes back to the value in effect.
- The page has the saved theme and the matching browser bar color from the first paint.
- Closing or leaving `/play` right after changing a setting no longer loses the change.
- Moonlight clients always start with the host cursor visible. `Ctrl+Alt+Shift+N` now hides or shows it only for the current streams and is no longer saved; an existing `show_cursor` line in `mizar.conf` is ignored.
- Settings, toolbar customization and toolbar popovers in `/play` scroll on phones again. A panel that had been dragged in landscape, or a popover opened from a moved toolbar, could extend past the screen and leave its lower part out of reach. Scrolling to the end of a panel no longer moves the page behind it.
- Unpairing a Moonlight client also ends its active streams. Revoking a web login, signing out or changing the password ends the streams started with the affected logins. Unpairing, signing out and revoking logins report an error when the change cannot be saved, instead of appearing to work until the next restart.
- A login that races an administrator password change no longer stays valid. When the limit of 32 web logins is reached, the least recently used one is removed instead of the oldest.
- A Moonlight device name with a multi-byte character at the length limit, or with invalid text, no longer breaks the client list. A malformed request on the control socket no longer ends the core.
- Saving settings checks everything first and changes nothing when a value is rejected. A live setting restored to its default takes effect at once, and a changed display, audio device or bind address is marked as waiting for a restart.
- The log download hides tokens, credentials and the home folder like the diagnostics export does.
- `/play` offers HDR only when the host's encoder supports it.
- Adaptive bitrate stays under a device's own limit, also after the host limit changes.
- Switching, creating or removing a display from `/play` no longer holds up input and other clients.
- A stream of the virtual display follows it when it has to be recreated, instead of showing the main display. A cursor change made during such a change is no longer lost.
- The app reports a core that hangs while starting instead of showing Starting forever, and Reconnect works while the core is not ready. An expired pairing request clears its badge, and the next one notifies again.
- Saving an app after the list changed elsewhere reloads the list and keeps the draft, so it can be saved again.
- If the `/play` button editor cannot be loaded, for example in a tab left open across an update, the page says so and asks for a refresh instead of doing nothing.
- The `/play` toolbar can be dragged from anywhere on it, including its buttons and stats. When it is too narrow for its content on a touch screen, swipe sideways to scroll the buttons and up or down to move the toolbar. The separate drag grip and its setting are gone; reset the position from the toolbar customizer.
- Clicks and drags in `/play` land where the pointer is even when the network drops pointer moves.
- The `/play` speaker button shows sound as off when the browser blocks autoplay or the volume is zero, and turning it on always brings sound back. On iPhone and iPad, where pages cannot change the volume, the slider is replaced by a hint.
- Switching the microphone off in `/play` stops recording at once instead of at the next reconnect. If the browser refuses the microphone, the panel says so and offers a retry.
- `/play` no longer counts a freeze when a static screen merely makes the browser request a keyframe. The freeze count in the performance overlay and the toolbar status now reflect real stalls.
- ScreenCaptureKit keeps zero-composition full-display capture up to 300 Hz to preserve 4K GPU headroom, automatically enables `ignoreShadowsDisplay` above 300 Hz to avoid the macOS 2-VBlank half-rate lockstep with fullscreen Metal apps, and exposes backend diagnostic overrides via `MIZAR_MACOS_SCK_PIPELINE`.
- The transfer drawer displays the actual server paths. Default uploads go directly to `~/Downloads/Mizar` in sandbox mode and to `~/Downloads/Mizar/webplay` when Home access is enabled.
- Native and browser diagnostics redact sensitive headers, quoted values, embedded credentials and local authentication tokens. Native JSON exports also filter nested fields before saving.
- The host shell reports missing bundled assets and configuration failures separately from a normal shutdown, without repeated restarts.
- Saving the clipboard switch now starts or stops the macOS worker and discards pending output on disable. File transfer requests use a consistent permission and directory policy.
- Remote access indicators and sharing actions now reflect the active listener and access policy. Streaming-only sessions no longer show administrator upload-directory controls.
- Removed the hardcoded 150 ms detached sleep threads in HTTP `/api/restart` and `/api/shutdown` in favor of response-completion callbacks, unified Swift `CoreProcessSupervisor.terminate` into a single deadline budget, and fixed a dangling `clearInspectorSession()` call in `CustomButtonsOverlay.vue`.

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
