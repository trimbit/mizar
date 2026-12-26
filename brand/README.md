# Mizar brand

Open [`index.html`](index.html) in a browser for the full guide (English and 简体中文). The hero is live: the pointer carries the companion star.

**Idea.** Mizar looks like one star and is really two. The pair was an old eyesight test. Mizar the app aims for the reverse: two machines, seen as one.

**Symbol.** Contours of equal light around Mizar and Alcor, computed from their real brightness ratio (6.03 : 1) and the inverse-square law. Close in there are two stars; further out one light surrounds both. The rounded square is the screen. Seen from the side, the same light has a tall and a short peak, which is the M of the wordmark.

## What to use

| Need | File |
| --- | --- |
| Logo on a light ground | `logo/mizar-lockup.svg` |
| Logo on a dark ground | `logo/mizar-lockup-on-night.svg` |
| Symbol below 40 px | `logo/mizar-symbol-small.svg` |
| One colour | `logo/mizar-symbol-mono.svg`, `logo/mizar-lockup-mono.svg` |
| App icon | `icon/app-icon-1024.png` |
| Menu bar states | `status/*.svg` |
| README header, social card | `visual/banner-en.jpg`, `visual/banner-zh.jpg`, `visual/social.jpg` |
| Key visual, wallpapers, animation | `visual/keyvisual-wide.webp`, `wallpaper/`, `motion/` |
| Colours | `tokens.css` |

Keep half a symbol of clear space. Do not recolour, rotate, stretch or outline the logo. `--mizar-alpha` (red) is for live moments only and never appears on the icon, where it would read as a notification badge.

## Regenerating

Outputs are committed, so the app build and CI never run these scripts.

```bash
node brand/src/build.mjs                       # logos, icons, status glyphs, tokens and the product files below
node brand/src/motion.mjs /tmp/frames 1280 640 # animation frames, then encode with ffmpeg at 30 fps
node brand/src/plates.mjs /tmp/plates.json     # geometry for the key visual, then render with keyvisual.py in Blender
```

`build.mjs` needs `rsvg-convert` (`brew install librsvg`). It also writes these product files, which should not be edited by hand:

- `macos/MizarApp/Resources/Mizar.icns`
- `macos/MizarApp/Sources/Mizar/StatusGlyphPaths.swift`
- `src_assets/common/assets/web/admin/lib/mizarMark.ts`
- `src_assets/common/assets/web/public/images/mizar*`

`fonts/` holds subsets of Instrument Sans and Noto Sans SC (both OFL) for the guide and banners only. After changing Chinese copy, rebuild them with `src/fonts.py` or missing characters fall back to a system font. `src/banner.html` is the source of the banners.
