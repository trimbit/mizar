"""Rebuild brand/fonts: python3 fonts.py <InstrumentSans.ttf> <NotoSansSC.ttf> (needs fonttools, brotli)."""
import pathlib
import subprocess
import sys

brand = pathlib.Path(__file__).resolve().parent.parent
text = "".join(p.read_text() for p in [brand / "index.html", brand / "src/banner.html"] if p.exists())
han = "".join(sorted({c for c in text if ord(c) > 0x2E7F or c in "“”"}))
for source, name, glyphs in [
    (sys.argv[1], "instrument-sans", ["--unicodes=U+0020-007E,U+00A0-00FF,U+0391-03C9,U+2013-2026,U+2032,U+2192"]),
    (sys.argv[2], "noto-sans-sc-subset", [f"--text={han}"]),
]:
    subprocess.run([sys.executable, "-m", "fontTools.subset", source, *glyphs, "--flavor=woff2",
                    "--layout-features=*", f"--output-file={brand / 'fonts' / name}.woff2"], check=True)
