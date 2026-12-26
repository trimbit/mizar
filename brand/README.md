# Mizar brand

Open [`index.html`](index.html) in a browser for the guide (English and 简体中文). The dial at the top is live: the pointer moves the light.

**Symbol.** Mizar and its companion Alcor. The lines join points of equal light, calculated from the real brightness ratio of the two stars (6.03 : 1) and the inverse-square law. The two arches of the M in the wordmark are the same light seen from the side.

**Material.** Dark metal with grooves along those lines, and two luminous enamel stars in polished bezels.

**Colour.** Black, silver and lume. In the product, hue is reserved for status.

## What to use

| Need | File |
| --- | --- |
| Logo on a light ground | `logo/mizar-lockup.svg` |
| Logo on a dark ground | `logo/mizar-lockup-light.svg` |
| Wordmark | `logo/mizar-wordmark.svg`, `logo/mizar-wordmark-light.svg` |
| Symbol below 40 px, wordmark below 80 px wide | `logo/mizar-symbol-small.svg`, `logo/mizar-wordmark-small.svg` |
| One colour | `logo/mizar-symbol-mono.svg`, `logo/mizar-symbol-mono-light.svg` |
| App icon | `icon/app-icon-1024.png` |
| Menu bar states | `status/*.svg` |
| README header, social card | `visual/banner.jpg`, `visual/social.jpg` |
| Hero image, wallpapers, animation | `visual/hero.jpg`, `wallpaper/`, `motion/` |
| Colours | `tokens.css` |

Keep half a symbol of clear space. Do not recolour, rotate, stretch or outline the logo. Use the name on its own or with a plain description of the product.

## Regenerating

Outputs are committed, so the app build and CI never run these scripts.

```bash
node brand/src/build.mjs   # everything below that is derived from the vectors and the renders
```

It needs `rsvg-convert` (`brew install librsvg`), and also writes these product files, which should not be edited by hand:

- `macos/MizarApp/Resources/Mizar.icns`
- `macos/MizarApp/Sources/Mizar/StatusGlyphPaths.swift`
- `src_assets/common/assets/web/public/images/mizar*`

The renders come from `src/dial.py` in Blender 5. Use absolute output paths, then run `build.mjs` again:

```bash
dial() { blender -b --factory-startup -P brand/src/dial.py -- "$@"; }
dial "$PWD/brand/icon/master/icon.png"      1024 1024 128
dial "$PWD/brand/icon/master/small.png"     512 512 96 star=1.42
dial "$PWD/brand/icon/master/square.png"    1024 1024 96 view=square             # iOS cuts the corners
dial "$PWD/brand/icon/master/maskable.png"  512 512 96 view=square scale=2.75    # Android safe zone
dial /tmp/hero.png     2560 1280 160 view=hero count=76                          # visual/hero.jpg
dial /tmp/desktop.png  3840 2160 128 view=hero count=76 sx=-.12 sy=.05 lens=48   # wallpaper/mizar-desktop.jpg
dial /tmp/phone.png    1290 2796 128 view=hero count=76 sx=.01 sy=.16 lens=62    # wallpaper/mizar-phone.jpg
dial /tmp/frames/      1280 640 32 view=square scale=3.2 frames=144              # motion/, 24 fps
```

`fonts/` holds subsets of Instrument Sans and Noto Sans SC (both OFL) for the guide only. After changing its Chinese copy, rebuild them with `src/fonts.py` or missing characters fall back to a system font.
