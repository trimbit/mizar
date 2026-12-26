# macOS ScreenCaptureKit Capture Pipeline & Troubleshooting

This document explains how Mizar selects the ScreenCaptureKit capture pipeline on macOS (`src/platform/macos/sc_capture_pipeline.h` and `src/platform/macos/sc_capture.m`), why ultra-high refresh rates behave differently from 120–300 Hz, and how to override the backend pipeline during diagnostics.

## Background and WindowServer Behavior

Apple's WindowServer chooses between two capture paths depending on `SCContentFilter` and `SCStreamConfiguration`.

1. **Direct full-display capture (`direct`)**
   Triggered when `excludingWindows` is empty (`@[]`), `ignoreShadowsDisplay` is `NO`, and `shouldBeOpaque` is `NO`. WindowServer captures the display output without an extra GPU composition pass. On Apple M4 at 4K 120 Hz, this saves roughly 1.5–3.1 ms of GPU time per frame for concurrent 3D workloads. Above 300 Hz (verified at 500 Hz), fullscreen Metal apps synced via `CAMetalDisplayLink` (`displaySyncEnabled = YES`) enter a strict 2-VBlank half-rate lockstep with direct full-display capture, capping capture and encoding at 250 FPS and increasing source GPU execution time.
2. **Independent composited capture**
   Triggered when `ignoreShadowsDisplay = YES`, `shouldBeOpaque = YES`, or `excludingWindows` contains at least one on-screen window on the target display (for example, macOS `StatusIndicator` windows at `layer = 2147483630` with an empty bundle identifier). WindowServer composites the display into the ScreenCaptureKit IOSurface independently of direct scanout, decoupling fullscreen Metal presentation from capture backpressure at 500 Hz.

Other tested `SCStreamConfiguration` knobs (`pixelFormat = 32BGRA`, `showsCursor = NO`, `queueDepth = 3`, `ignoreGlobalClipDisplay = YES`, explicit `sourceRect`, `excludingApplications:@[]`) and excluding off-screen windows (`isOnScreen == NO`) stay on the direct path and remain capped at 250 FPS at 1080p 500 Hz.

## Measured Single-Display Reference (Apple M4, macOS 26, HEVC)

All numbers were measured on a single 1x non-HiDPI virtual display with a fullscreen `CAMetalDisplayLink` Metal workload (`game_fps`) and identical VideoToolbox HEVC parameters (80 Mbps at 1080p, 150 Mbps at 4K).

| Scenario | Backend Pipeline | Source GPU P50 | SCK Capture FPS | VT Encode FPS | Notes |
|---|---|---:|---:|---:|---|
| 4K 120 Hz | `direct` | 1.76 ms | 120.0 | 107.5 | Hits M4 4K HEVC encoder ceiling (9.29 ms/frame) with lowest GPU overhead |
| 4K 120 Hz | `ignore_shadows` | 4.84 ms | 120.1 | 107.4 | Same encode rate, +3.1 ms WindowServer GPU composition |
| 4K 120 Hz | `opaque` | 4.86 ms | 119.7 | 107.7 | Same encode rate, +3.1 ms WindowServer GPU composition |
| 4K 120 Hz | `exclude_indicator` | 3.12–4.87 ms | 120.0 | 107.5 | Same encode rate, +1.4–3.1 ms WindowServer GPU composition |
| 1080p 240 Hz | `direct` | 0.454 ms | 238.1 | 238.1 | Full rate |
| 1080p 300 Hz | `direct` | 0.454 ms | 298.4 | 298.4 | Full rate |
| 1080p 500 Hz | `direct` | 0.495–0.625 ms | 249.9 | 249.9 | Locked to 2-VBlank half rate (250 FPS) |
| 1080p 500 Hz | `ignore_shadows` | 0.462 ms | 441.2 | 372.0 | Default above 300 Hz, drops desktop window shadows only |
| 1080p 500 Hz | `opaque` | 0.454 ms | 401.7 | 363.0 | Semi-transparent desktop surfaces may render with solid white backing |
| 1080p 500 Hz | `opaque_noshadow` | 0.456 ms | 493.5 | 380.9 | Fastest capture, combines both visual trade-offs |
| 1080p 500 Hz | `exclude_indicator` | 0.455–0.457 ms | 388.8–416.3 | 357.8–375.7 | Preserves desktop shadows and translucency, hides macOS recording indicator |

## Default Policy and Backend Overrides

In default `auto` mode (`src/platform/macos/sc_capture_pipeline.h`), Mizar uses `effective_hz = max(display_hz, target_fps)`.

- At or below `300.5 Hz` (covering 60, 120, 144, 240, and 300 Hz), Mizar uses `direct`.
- Above `300.5 Hz` (such as 360, 480, and 500 Hz), Mizar enables `ignoreShadowsDisplay = YES` on macOS 14+ (`ignore_shadows`), keeping `excludingWindows:@[]`.

For diagnostics and A/B testing without recompiling, set `MIZAR_MACOS_SCK_PIPELINE` in the backend process environment.

| `MIZAR_MACOS_SCK_PIPELINE` value | Accepted aliases | Behavior |
|---|---|---|
| `auto` (default) | empty or unrecognized | `direct` at `<= 300 Hz`, `ignore_shadows` above `300 Hz` |
| `direct` | `off`, `none` | Force full-display direct capture (`excludingWindows:@[]`, both flags `NO`) |
| `ignore_shadows` | `ignore-shadows`, `noshadow` | Force `config.ignoreShadowsDisplay = YES` (`excludingWindows:@[]`) |
| `opaque` | `should_be_opaque`, `should-be-opaque` | Force `config.shouldBeOpaque = YES` (`excludingWindows:@[]`) |
| `opaque_noshadow` | `opaque-noshadow`, `opaque_ignore_shadows`, `both` | Force both `shouldBeOpaque = YES` and `ignoreShadowsDisplay = YES` |
| `exclude_indicator` | `exclude-indicator`, `status_indicator`, `indicator` | Exclude macOS `StatusIndicator` windows with post-start `updateContentFilter:` refresh at 500 ms (retrying once at 1500 ms if none appeared yet) |

## Verifying the Active Pipeline in Logs

Every `SCCapture` start logs the resolved pipeline mode in `~/Library/Application Support/Mizar/mizar.log`.

```text
[SCCapture] source=1920x1080 -> sck=1920x1080 -> target=1920x1080 at 500Hz (display=500.00Hz, pacing=zero, pipeline=ignore_shadows, downscale=none, qdepth=8, pixfmt=420v, colorSpace=kCGColorSpaceSRGB, colorMatrix=ITU_R_601_4)
```

If high-refresh capture unexpectedly caps at half of the display refresh rate, check the `pipeline=` field first, verify whether `display=` and `target=` exceeded 300 Hz, and compare against `MIZAR_MACOS_SCK_PIPELINE=ignore_shadows` or `MIZAR_MACOS_SCK_PIPELINE=exclude_indicator`.
